defmodule Mix.Tasks.Sig.Repl do
  @moduledoc """
  Starts a Sigma REPL.

  Usage: mix sig.repl
  """
  use Mix.Task

  @shortdoc "Start Sigma REPL"

  alias Sigma.Compiler
  alias Sigma.Typechecker.Env

  def run(_args) do
    Mix.Task.run("compile", [])

    IO.puts(
      "#{IO.ANSI.bright()}Sigma REPL (Idris2-like syntax targeting Erlang)#{IO.ANSI.reset()}"
    )

    IO.puts("Type :quit to exit, :reset to clear environment.")

    # Step 1: Compile priv
    IO.puts("--- Compiling priv (priv/sigma/**/*.sig) ---")
    lib_files = Path.wildcard("priv/sigma/**/*.sig") |> Enum.sort()
    # Ensure Prelude is first
    prelude = "priv/sigma/Prelude.sig"

    files =
      if File.exists?(prelude), do: [prelude | List.delete(lib_files, prelude)], else: lib_files

    IO.puts("Loading Standard Library...")
    env = load_files(files, %Env{})
    IO.puts("Ready.\n")

    repl_loop(env, [], [], 1)
  end

  defp repl_loop(env, imports, decls, line_num) do
    input = IO.gets("#{IO.ANSI.cyan()}σ>#{IO.ANSI.reset()} ")

    case input do
      :eof ->
        :ok

      _ ->
        trimmed = String.trim(input)

        cond do
          trimmed == ":quit" ->
            :ok

          trimmed == ":reset" ->
            IO.puts("Environment reset.")
            repl_loop(%Env{}, [], [], line_num)

          trimmed == "" ->
            repl_loop(env, imports, decls, line_num)

          String.starts_with?(trimmed, "import ") ->
            # Add to imports
            repl_loop(env, [trimmed | imports], decls, line_num + 1)

          true ->
            {new_env, new_decls} = handle_input(trimmed, env, imports, decls, line_num)
            repl_loop(new_env, imports, new_decls, line_num + 1)
        end
    end
  end

  defp handle_input(input, env, imports, decls, line_num) do
    mod_name = "Repl#{line_num}"
    imports_str = imports |> Enum.reverse() |> Enum.join("\n")
    decls_str = decls |> Enum.reverse() |> Enum.join("\n")

    # Try as expression first
    source = """
    module #{mod_name} where
    #{imports_str}
    #{decls_str}
    repl_val : ?_
    repl_val = #{input}
    """

    case Compiler.compile_module(source, env: env) do
      {:ok, mod, bin, _ast, _new_env, _state} ->
        Compiler.load_module(mod, bin)

        if :erlang.function_exported(mod, :repl_val, 0) do
          try do
            res = apply(mod, :repl_val, [])
            IO.inspect(res, label: "Result")
          rescue
            e -> IO.puts("#{IO.ANSI.red()}Runtime error:#{IO.ANSI.reset()} #{inspect(e)}")
          end
        end

        {env, decls}

      {:error, _} ->
        # Try as a full declaration
        source_decl = """
        module #{mod_name} where
        #{imports_str}
        #{decls_str}
        #{input}
        """

        case Compiler.compile_module(source_decl, env: env) do
          {:ok, mod, bin, _ast, new_env, _state} ->
            Compiler.load_module(mod, bin)
            IO.puts("Defined.")
            {new_env, [input | decls]}

          {:error, reason} ->
            IO.puts("#{IO.ANSI.red()}Error:#{IO.ANSI.reset()} #{inspect(reason)}")
            {env, decls}
        end
    end
  end

  defp load_files(files, env) do
    Enum.reduce(files, env, fn file, current_env ->
      case Compiler.compile_module(File.read!(file), source_path: file, env: current_env) do
        {:ok, mod, bin, _ast, new_env, _state} ->
          Compiler.load_module(mod, bin)
          new_env

        {:error, _reason} ->
          # Skip failing files for REPL startup
          current_env
      end
    end)
  end
end

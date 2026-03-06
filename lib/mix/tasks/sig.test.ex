defmodule Mix.Tasks.Sig.Test do
  @moduledoc """
  Compiles the Sigma Base Library and then the Sigma test suite,
  then executes the main function in the Test module.

  Usage: mix sig.test
  """
  use Mix.Task

  @shortdoc "Run Sigma Tests"

  alias Sigma.Compiler

  def run(_args) do
    Mix.Task.run("compile", [])
    File.mkdir_p!("ebin")
    :code.add_patha(~c"ebin")

    IO.puts("\n#{IO.ANSI.bright()}=== Sigma Test Runner ===#{IO.ANSI.reset()}\n")

    # Step 1: Compile priv
    IO.puts("--- Compiling priv (priv/sigma/**/*.sig) ---")
    lib_files = Path.wildcard("priv/sigma/**/*.sig") |> Enum.sort()
    # Ensure Prelude is first
    prelude = "priv/sigma/Prelude.sig"

    lib_files =
      if File.exists?(prelude), do: [prelude | List.delete(lib_files, prelude)], else: lib_files

    env = multi_pass_compile(lib_files, %Sigma.Typechecker.Env{}, 1, "priv")

    # Step 2: Compile tests
    IO.puts("\n--- Compiling test suite (test/sigma/**/*.sig) ---")
    test_files = Path.wildcard("test/sigma/**/*.sig") |> Enum.sort()

    if test_files == [] do
      IO.puts("No .sig test files found in test/sigma/")
    else
      _test_env = multi_pass_compile(test_files, env, 1, "tests")

      # Step 3: Run Test.main if it exists
      IO.puts("\n--- Running Tests ---")
      run_test_main()
    end
  end

  defp multi_pass_compile([], env, _pass, _label), do: env

  defp multi_pass_compile(files, env, pass, label) do
    IO.puts("\n  Pass #{pass} (#{length(files)} remaining)...")

    {failing, new_env, successes} =
      Enum.reduce(files, {[], env, 0}, fn file, {rem, acc_env, ok} ->
        source = File.read!(file)

        case Compiler.compile_module(source, source_path: file, env: acc_env) do
          {:ok, mod, bin, _ast, next_env, _state} ->
            Compiler.load_module(mod, bin)
            {rem, next_env, ok + 1}

          {:error, reason} ->
            {rem ++ [{file, reason}], acc_env, ok}
        end
      end)

    if successes == 0 and length(failing) > 0 do
      IO.puts("\n  #{IO.ANSI.red()}Stuck on #{length(failing)} files:#{IO.ANSI.reset()}")

      Enum.each(failing, fn {file, reason} ->
        IO.puts("    ✗ #{file}: #{inspect(reason)}")
      end)

      new_env
    else
      remaining = Enum.map(failing, &elem(&1, 0))

      if remaining == [] do
        IO.puts("  All #{label} files compiled.")
        new_env
      else
        multi_pass_compile(remaining, new_env, pass + 1, label)
      end
    end
  end

  defp run_test_main do
    # Look for a module named Test or Main with a main/0 function
    candidates = [:Test, :Main]

    found =
      Enum.find(candidates, fn mod ->
        Code.ensure_loaded?(mod) and function_exported?(mod, :main, 0)
      end)

    if found do
      IO.puts("Executing #{found}.main()...\n")

      try do
        res = apply(found, :main, [])
        IO.puts("\n#{IO.ANSI.green()}Success!#{IO.ANSI.reset()} Result: #{inspect(res)}")
      rescue
        e -> IO.puts("#{IO.ANSI.red()}Runtime error:#{IO.ANSI.reset()} #{inspect(e)}")
      end
    else
      IO.puts(
        "Could not find Test.main/0 or Main.main/0. Please ensure your test files define one."
      )
    end
  end
end

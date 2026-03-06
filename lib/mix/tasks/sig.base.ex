defmodule Mix.Tasks.Sig.Base do
  @moduledoc """
  Compiles all Sigma .sig standard library files, sharing the accumulated type
  environment across compilations.

  Usage: mix sig.base
  """
  use Mix.Task

  @shortdoc "Compile Sigma Base Library"

  alias Sigma.Compiler

  def run(_args) do
    Mix.Task.run("compile", [])

    files = Path.wildcard("priv/sigma/**/*.sig") |> Enum.sort()

    # We want to ensure Prelude.sig is compiled first if it exists
    prelude = "priv/sigma/Prelude.sig"

    files =
      if File.exists?(prelude) do
        [prelude | List.delete(files, prelude)]
      else
        files
      end

    total = length(files)

    IO.puts("\n#{IO.ANSI.bright()}=== Sigma priv Compilation Report ===#{IO.ANSI.reset()}")
    IO.puts("Found #{total} .sig files\n")

    IO.puts("Compiling...\n")

    results = compile_in_order(files)

    # Summary
    passed = Enum.count(results, fn {_, status, _} -> status == :ok end)
    failed = total - passed

    IO.puts("\n#{IO.ANSI.bright()}=== Summary ===#{IO.ANSI.reset()}")
    IO.puts("#{IO.ANSI.green()}PASS: #{passed}/#{total}#{IO.ANSI.reset()}")

    if failed > 0 do
      IO.puts("#{IO.ANSI.red()}FAIL: #{failed}/#{total}#{IO.ANSI.reset()}")
      IO.puts("\n#{IO.ANSI.bright()}Failed files:#{IO.ANSI.reset()}")

      results
      |> Enum.filter(fn {_, status, _} -> status == :error end)
      |> Enum.each(fn {file, _, reason} ->
        short_reason = reason |> String.slice(0, 120) |> String.replace("\n", " ")
        IO.puts("  #{IO.ANSI.red()}✗#{IO.ANSI.reset()} #{file}: #{short_reason}")
      end)
    end

    IO.puts("")
  end

  defp compile_in_order(files) do
    {results, _final_env} =
      Enum.reduce(files, {[], %Sigma.Typechecker.Env{}}, fn file, {acc, env} ->
        {status, reason, new_env} = compile_file(file, env)

        label =
          if status == :ok,
            do: "#{IO.ANSI.green()}✓#{IO.ANSI.reset()}",
            else: "#{IO.ANSI.red()}✗#{IO.ANSI.reset()}"

        mod_hint =
          file
          |> String.replace_prefix("priv/sigma/", "")
          |> String.replace_suffix(".sig", "")
          |> String.replace("/", ".")

        IO.puts("  #{label} #{file} (#{mod_hint})")

        {[{file, status, reason} | acc], new_env}
      end)

    Enum.reverse(results)
  end

  defp compile_file(file, env) do
    try do
      source = File.read!(file)

      case Compiler.compile_module(source, source_path: file, env: env) do
        {:ok, mod, bin, _ast, new_env, _state} ->
          Compiler.load_module(mod, bin)
          {:ok, "", new_env}

        {:error, reason} ->
          {:error, inspect(reason), env}

        other ->
          {:error, inspect(other), env}
      end
    rescue
      e -> {:error, "#{inspect(e.__struct__)}: #{Exception.message(e)}", env}
    catch
      kind, value -> {:error, "#{kind}: #{inspect(value)}", env}
    end
  end
end

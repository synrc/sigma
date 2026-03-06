defmodule Mix.Tasks.Sig.Compile do
  @moduledoc """
  Compiles a single Sigma .sig file.

  Usage: mix sig.compile <file_path>
  """
  use Mix.Task

  @shortdoc "Compile a Sigma file"

  alias Sigma.Compiler

  def run([file_path | _]) do
    Mix.Task.run("compile", [])

    if File.exists?(file_path) do
      source = File.read!(file_path)

      case Compiler.compile_module(source, source_path: file_path) do
        {:ok, mod, bin, _ast, _env, _state} ->
          Compiler.load_module(mod, bin)
          IO.puts("Successfully compiled #{file_path} as module #{mod}")

          # Optional: save to beam?
          ebin_dir = "ebin"
          File.mkdir_p!(ebin_dir)
          beam_path = Path.join(ebin_dir, "#{mod}.beam")
          File.write!(beam_path, bin)
          IO.puts("BEAM written to #{beam_path}")

        {:error, reason} ->
          IO.puts("#{IO.ANSI.red()}Compilation failed:#{IO.ANSI.reset()}")
          IO.puts(inspect(reason, pretty: true))

        other ->
          IO.puts("#{IO.ANSI.red()}Unexpected error:#{IO.ANSI.reset()}")
          IO.puts(inspect(other, pretty: true))
      end
    else
      IO.puts("File not found: #{file_path}")
    end
  end

  def run(_) do
    IO.puts("Usage: mix sig.compile <file_path>")
  end
end

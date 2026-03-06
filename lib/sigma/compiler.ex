defmodule Sigma.Compiler do
  @moduledoc """
  Main entry point for the Sigma compiler.
  Orchestrates Lexing, Layout, Parsing, Typechecking, and Codegen.
  """

  alias Sigma.Lexer
  alias Sigma.Layout
  alias Sigma.Parser
  alias Sigma.Typechecker
  alias Sigma.Codegen

  def compile_module(source_code, opts \\ []) do
    env = Keyword.get(opts, :env, %Typechecker.Env{})
    source_path = Keyword.get(opts, :source_path)

    with {:ok, tokens} <- Lexer.lex(source_code),
         resolved <- Layout.resolve(tokens),
         {:ok, ast} <- Parser.parse(resolved) do
      # Handle foreign Erlang module if it exists
      foreign_mod =
        if source_path do
          erl_path = String.replace(source_path, ".sig", "_FFI.erl")

          if File.exists?(erl_path) do
            case compile_erl(erl_path) do
              {:ok, mod} -> mod
              _ -> nil
            end
          end
        end

      mod_env = Typechecker.build_env(ast, env)

      case Typechecker.check_module(ast, mod_env) do
        {:ok, elab_ast, state} ->
          codegen_opts = if foreign_mod, do: [foreign_mod: foreign_mod], else: []

          case Codegen.generate(elab_ast, codegen_opts) do
            {:ok, forms} ->
              case :compile.forms(forms, [:return_errors, :debug_info]) do
                {:ok, mod, bin} ->
                  {:ok, mod, bin, elab_ast, mod_env, state}

                {:error, errors, warnings} ->
                  {:error, {:erl_compile, errors, warnings}}
              end

            err ->
              err
          end

        err ->
          err
      end
    else
      err -> err
    end
  end

  defp compile_erl(path) do
    # Simple compilation for FFI modules
    case :compile.file(String.to_charlist(path), [
           :return_errors,
           :debug_info,
           {:outdir, ~c"ebin"}
         ]) do
      {:ok, mod} ->
        :code.purge(mod)
        :code.load_file(mod)
        {:ok, mod}

      err ->
        err
    end
  end

  def load_module(mod, bin) do
    :code.load_binary(mod, ~c"#{mod}.beam", bin)
  end
end

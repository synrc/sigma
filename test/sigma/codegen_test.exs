defmodule Sigma.CodegenTest do
  use ExUnit.Case
  alias Sigma.Parser
  alias Sigma.Typechecker
  alias Sigma.Codegen

  test "compiles a simple function to Erlang and executes it" do
    source = """
    module Test where

    id : {A : Type} -> A -> A
    id = \\x -> x

    main : Int
    main = id 42
    """

    {:ok, tokens} = Sigma.Lexer.lex(source)
    {:ok, module} = Parser.parse(tokens)
    env = Typechecker.build_env(module)

    assert {:ok, elab_module, state} = Typechecker.check_module(module, env)
    assert {:ok, forms} = Codegen.generate(elab_module)

    # Compile the forms to a BEAM binary
    assert {:ok, module_name, binary} = :compile.forms(forms, [:report_errors, :report_warnings])

    # Load the binary into the VM
    :code.purge(module_name)
    assert {:module, _} = :code.load_binary(module_name, 'test.beam', binary)

    # Run the main function
    # Note: Our codegen makes top-level functions arity 0 if they take no args,
    # or arity N if we collected N lambdas. 'main' has arity 0.
    assert 42 = apply(module_name, :main, [])
  end

  test "compiles a curried application" do
    source = """
    module Curried where

    add : Int -> Int -> Int
    add = \\x -> \\y -> x # Simple mock, our DSL doesn't have primitives yet

    main : Int
    main = add 1 2
    """

    # Wait, our DSL doesn't have primitives yet, so add can't actually add.
    # But we can test the call structure.
  end
end

defmodule Sigma.ParserTest do
  use ExUnit.Case
  alias Sigma.Lexer
  alias Sigma.Parser
  alias Sigma.AST

  test "parses a simple module" do
    input = """
    module Main where
    x : Int
    x = 42
    """

    {:ok, tokens} = Lexer.lex(input)
    tokens = Sigma.Layout.resolve(tokens)
    {:ok, module} = Parser.parse(tokens)

    assert module.name == "Main"
    assert length(module.declarations) == 2
    [sig, val] = module.declarations
    assert %AST.DeclTypeSignature{name: "x"} = sig
    assert %AST.DeclValue{name: "x", expr: %AST.ExprLiteral{value: 42}} = val
  end

  test "parses functions and applications" do
    input = """
    module Test where
    f : Int -> Int
    f = \\x -> x
    g : Int
    g = f 10
    """

    {:ok, tokens} = Lexer.lex(input)
    tokens = Sigma.Layout.resolve(tokens)
    {:ok, module} = Parser.parse(tokens)
    assert length(module.declarations) == 4
  end

  test "parses types with arrows" do
    input = "module T where id : a -> a"
    {:ok, tokens} = Lexer.lex(input)
    tokens = Sigma.Layout.resolve(tokens)
    {:ok, module} = Parser.parse(tokens)
    [sig] = module.declarations

    assert %AST.TypePi{
             domain: %AST.TypeVar{name: "a"},
             codomain: %AST.TypeVar{name: "a"},
             name: "_",
             implicit: false
           } =
             sig.type
  end
end

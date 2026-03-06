defmodule Sigma.LexerTest do
  use ExUnit.Case
  alias Sigma.Lexer

  test "lexes basic constructs" do
    input = """
    module Main
    import Data.List
    main : IO ()
    main = putStrLn "Hello, Sigma!"
    """

    {:ok, tokens} = Lexer.lex(input)
    assert length(tokens) > 0
    assert Enum.at(tokens, 0) == {:module, 1, 1}
    assert Enum.at(tokens, 1) == {:proper_name, 1, 8, "Main"}
    assert Enum.at(tokens, 2) == {:import, 2, 1}
  end

  test "lexes numbers and floats" do
    input = "123 45.67"
    {:ok, tokens} = Lexer.lex(input)
    assert Enum.at(tokens, 0) == {:number, 1, 1, 123}
    assert Enum.at(tokens, 1) == {:float, 1, 5, "45.67"}
  end

  test "lexes operators and symbols" do
    input = "x : Int -> Int"
    {:ok, tokens} = Lexer.lex(input)
    assert Enum.member?(tokens, {:colon, 1, 3})
    assert Enum.member?(tokens, {:arrow, 1, 9})
  end

  test "lexes identifiers" do
    input = "var1 Var2 _"
    {:ok, tokens} = Lexer.lex(input)
    assert Enum.at(tokens, 0) == {:var_ident, 1, 1, "var1"}
    assert Enum.at(tokens, 1) == {:proper_name, 1, 6, "Var2"}
    assert Enum.at(tokens, 2) == {:wildcard, 1, 11}
  end
end

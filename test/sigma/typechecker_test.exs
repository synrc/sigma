defmodule Sigma.TypecheckerTest do
  use ExUnit.Case
  alias Sigma.AST
  alias Sigma.Typechecker
  alias Sigma.Typechecker.Env

  test "infers type of Universe" do
    expr = %AST.TypeUniverse{level: 0}
    env = %Env{}
    state = %Sigma.Typechecker.State{}
    assert {:ok, {:universe, 1}, _st} = Typechecker.infer(env, state, expr)
  end

  test "infers type of Pi type" do
    expr = %AST.TypePi{
      name: "A",
      domain: %AST.TypeUniverse{level: 0},
      codomain: %AST.TypeVar{name: "A"}
    }

    env = %Env{}
    state = %Sigma.Typechecker.State{}
    assert {:ok, {:universe, 1}, _st} = Typechecker.infer(env, state, expr)
  end

  test "evaluates Identity function" do
    # \ (A : Type) (x : A) -> x
    id_idris = %AST.ExprLam{
      binder: "A",
      body: %AST.ExprLam{
        binder: "x",
        body: %AST.ExprVar{name: "x"}
      }
    }

    # App id_idris Type
    app_expr = %AST.ExprApp{func: id_idris, arg: %AST.TypeUniverse{level: 0}}

    env = %Env{}
    val = Typechecker.eval(app_expr, env)

    # Result should be a lambda waiting for x
    assert {:lam, closure} = val
    assert closure.binder == "x"
  end

  test "checks identity function type" do
    # id : (A : Type) -> (x : A) -> A
    # id = \A x => x
    id_term = %AST.ExprLam{
      binder: "A",
      body: %AST.ExprLam{
        binder: "x",
        body: %AST.ExprVar{name: "x"}
      }
    }

    id_type = %AST.TypePi{
      name: "A",
      domain: %AST.TypeUniverse{level: 0},
      codomain: %AST.TypePi{
        name: "x",
        domain: %AST.TypeVar{name: "A"},
        codomain: %AST.TypeVar{name: "A"}
      }
    }

    env = %Env{}
    state = %Sigma.Typechecker.State{}
    assert {:ok, _st} = Typechecker.check(env, state, id_term, Typechecker.eval(id_type, env))
  end

  test "checks a simple module" do
    input = """
    module Test where
    x : Type
    x = Int

    f : x -> x
    f = \\a -> a
    """

    {:ok, tokens} = Sigma.Lexer.lex(input)
    tokens = Sigma.Layout.resolve(tokens)
    {:ok, module} = Sigma.Parser.parse(tokens)

    env = Typechecker.build_env(module)
    assert {:ok, _elab, _st} = Typechecker.check_module(module, env)
  end

  test "solves a hole through unification" do
    input = """
    module Test where
    f : Int -> Int
    f = ?hole
    """

    {:ok, tokens} = Sigma.Lexer.lex(input)
    tokens = Sigma.Layout.resolve(tokens)
    {:ok, module} = Sigma.Parser.parse(tokens)

    env = Typechecker.build_env(module)
    assert {:ok, _elab, state} = Typechecker.check_module(module, env)

    # Check if hole's type was solved
    assert Map.has_key?(state.meta_types, 0)

    type_meta_id =
      case Map.get(state.meta_types, 0) do
        {:meta, id} -> id
      end

    # Should be Int -> Int (Value)
    assert Map.get(state.metas, type_meta_id)
  end

  test "resolves implicit argument through unification" do
    input = """
    module Test where
    id : {A : Type} -> A -> A
    id = \\x -> x

    main : Int
    main = id 42
    """

    {:ok, tokens} = Sigma.Lexer.lex(input)
    tokens = Sigma.Layout.resolve(tokens)
    {:ok, module} = Sigma.Parser.parse(tokens)

    env = Typechecker.build_env(module)
    assert {:ok, _elab, state} = Typechecker.check_module(module, env)

    # Check if id's type argument A (meta 0 or similar) was solved to Int
    # ?meta 0 will be the result of applying id to its first implicit arg
    # Actually meta 0 is solved to Int
    assert Enum.any?(Map.values(state.metas), fn v ->
             match?({:neutral, %Sigma.Typechecker.Neutral{head: "Int"}}, v)
           end)
  end
end

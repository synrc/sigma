defmodule Sigma.PreludeTest do
  use ExUnit.Case
  alias Sigma.Lexer
  alias Sigma.Parser
  alias Sigma.Typechecker
  alias Sigma.Codegen

  @prelude_path "priv/sigma/Prelude.sig"
  @list_path "priv/sigma/Data/List.sig"

  test "parses, typechecks and compiles the Prelude" do
    source = File.read!(@prelude_path)

    {:ok, tokens} = Lexer.lex(source)
    {:ok, module} = Parser.parse(tokens)

    # Verify module structure
    assert module.name == "Prelude"

    env = Typechecker.build_env(module)

    # Verify environment contains our types and constructors
    assert Map.has_key?(env.entries, "Nat")
    assert Map.has_key?(env.entries, "Z")
    assert Map.has_key?(env.entries, "S")
    assert Map.has_key?(env.entries, "Bool")
    assert Map.has_key?(env.entries, "plus")

    # Typecheck the module
    assert {:ok, elab_module, _state} = Typechecker.check_module(module, env)

    # Codegen to Erlang
    assert {:ok, forms} = Codegen.generate(elab_module)

    # Verify Erlang AST contains the constructors and foreign functions
    export_all? =
      Enum.any?(forms, fn
        {:attribute, _, :compile, :export_all} -> true
        _ -> false
      end)

    assert export_all?

    # Check for some expected functions
    func_names =
      Enum.flat_map(forms, fn
        {:function, _, name, _arity, _} -> [Atom.to_string(name)]
        _ -> []
      end)

    assert "Z" in func_names
    assert "S" in func_names
    assert "plus" in func_names
    assert "not" in func_names

    # 3. Execution Verification
    # Compile the forms to a BEAM binary
    assert {:ok, module_name, binary} = :compile.forms(forms, [:report_errors, :report_warnings])

    # Load the binary into the VM
    :code.purge(module_name)
    assert {:module, _} = :code.load_binary(module_name, ~c"prelude.beam", binary)

    # Test 'not' function
    assert :False = apply(module_name, :not, [:True])
    assert :True = apply(module_name, :not, [:False])

    # Test recursive 'plus' function
    # 1 + 2 = 3
    n1 = {:S, :Z}
    n2 = {:S, {:S, :Z}}
    n3 = {:S, {:S, {:S, :Z}}}
    assert n3 == apply(module_name, :plus, [n1, n2])

    # Test recursive 'multiply' function
    # 2 * 2 = 4
    # S S Z * S S Z = S S S S Z
    n4 = {:S, {:S, :Z}}
    n4_4 = {:S, {:S, {:S, {:S, :Z}}}}
    assert n4_4 == apply(module_name, :multiply, [n4, n4])
    assert n4_4 == apply(module_name, :multiply, [n4, n4])

    # 4. Hierarchical Module Verification (Data.List)
    source_list = File.read!(@list_path)
    {:ok, tokens_list} = Lexer.lex(source_list)
    {:ok, module_list} = Parser.parse(tokens_list)

    assert module_list.name == "Data.List"

    # We use the prelude env to provide 'Nat', 'Z', 'S'
    assert {:ok, elab_list, _state_list} = Typechecker.check_module(module_list, env)
    assert {:ok, forms_list} = Codegen.generate(elab_list)
    IO.inspect(forms_list, label: "Data.List forms")

    assert {:ok, list_mod, list_bin} =
             :compile.forms(forms_list, [:report_errors, :report_warnings])

    assert list_mod == :"Data.List"

    :code.purge(list_mod)
    assert {:module, _} = :code.load_binary(list_mod, ~c"Data.List.beam", list_bin)

    IO.inspect(list_mod.module_info(:exports), label: "Data.List exports")

    # Test 'length' on a small list
    # length [1, 2] = 2
    l1 = {:Cons, :Z, {:Cons, :Z, :Nil}}
    l_len = {:S, {:S, :Z}}
    assert l_len == apply(list_mod, :length, [l1])
  end
end

defmodule Sigma.Codegen do
  @moduledoc """
  Translates elaborated Sigma AST into Erlang Abstract Format.
  """
  alias Sigma.AST

  @doc """
  Generates Erlang forms for a Sigma module.
  """
  def generate(%AST.Module{name: mod_name, declarations: decls}, opts \\ []) do
    foreign_mod_opt = Keyword.get(opts, :foreign_mod)
    current_mod = String.to_atom(mod_name)

    # Standard Erlang attributes
    module_attr = {:attribute, 1, :module, current_mod}
    compile_attr = {:attribute, 1, :compile, :no_auto_import}
    export_all = {:attribute, 1, :compile, :export_all}

    foreign_mod = foreign_mod_opt || String.to_atom(mod_name <> "_FFI")

    globals =
      Enum.flat_map(decls, fn
        %AST.DeclValue{name: n, expr: expr} ->
          {binders, _} = collect_lambdas(expr, [])
          [{n, length(binders)}]

        %AST.DeclForeign{name: n, type: type} ->
          [{n, type_arity(type)}]

        %AST.DeclData{constructors: ctors} ->
          Enum.map(ctors, fn %AST.DeclTypeSignature{name: cn, type: type} ->
            {cn, type_arity(type)}
          end)

        _ ->
          []
      end)
      |> Map.new()

    functions = Enum.flat_map(decls, &generate_decl(&1, globals, foreign_mod, current_mod))

    forms = [module_attr, compile_attr, export_all] ++ functions ++ [{:eof, 1}]
    {:ok, forms}
  end

  defp generate_decl(%AST.DeclValue{name: name, expr: expr}, globals, _foreign_mod, current_mod) do
    # For now, we assume simple top-level functions.
    # We extract binders if it's a lambda chain.
    {binders, body} = collect_lambdas(expr, [])
    arity = length(binders)

    erl_name = String.to_atom(name)
    erl_args = Enum.map(binders, fn b -> {:var, 1, binder_to_erl_var(b)} end)

    bound_vars = MapSet.new(binders)
    erl_body = generate_expr(body, bound_vars, globals, current_mod)

    # Note: If arity is 0, it's a constant. In Erlang, we still make it a function of arity 0.
    clause = {:clause, 1, erl_args, [], [erl_body]}
    [{:function, 1, erl_name, arity, [clause]}]
  end

  defp generate_decl(
         %AST.DeclForeign{name: name, type: type},
         _globals,
         foreign_mod,
         _current_mod
       ) do
    func_name = String.to_atom(name)
    arity = type_arity(type)

    args =
      if arity > 0,
        do: Enum.map(1..arity, fn i -> {:var, 1, String.to_atom("A#{i}")} end),
        else: []

    call = {:call, 1, {:remote, 1, {:atom, 1, foreign_mod}, {:atom, 1, func_name}}, args}
    [{:function, 1, func_name, arity, [{:clause, 1, args, [], [call]}]}]
  end

  defp generate_decl(%AST.DeclData{constructors: ctors}, _globals, _foreign_mod, _current_mod) do
    Enum.map(ctors, fn %AST.DeclTypeSignature{name: name, type: type} ->
      arity = type_arity(type)
      func_name = String.to_atom(name)

      args =
        if arity > 0,
          do: Enum.map(1..arity, fn i -> {:var, 1, String.to_atom("A#{i}")} end),
          else: []

      # Constructor returns a tuple: {Name, Args...}
      # Optimization: 0-arity constructors can be just atoms.
      body =
        if arity == 0 do
          {:atom, 1, func_name}
        else
          {:tuple, 1, [{:atom, 1, func_name} | args]}
        end

      {:function, 1, func_name, arity, [{:clause, 1, args, [], [body]}]}
    end)
  end

  defp generate_decl(_, _, _, _), do: []

  defp collect_lambdas(%AST.ExprLam{binder: b, body: body}, acc) do
    collect_lambdas(body, acc ++ [b])
  end

  defp collect_lambdas(expr, acc), do: {acc, expr}

  defp generate_expr(expr, bound, globals, current_mod) do
    case expr do
      %AST.ExprLiteral{value: val} when is_integer(val) ->
        {:integer, 1, val}

      %AST.ExprLiteral{value: val} when is_binary(val) ->
        {:string, 1, String.to_charlist(val)}

      %AST.ExprVar{name: name, module: m} ->
        current_mod_name = Atom.to_string(current_mod)

        cond do
          MapSet.member?(bound, name) ->
            {:var, 1, binder_to_erl_var(name)}

          m != nil and m != current_mod_name ->
            # Remote call (assume arity 0 if just the var)
            {:call, 1,
             {:remote, 1, {:atom, 1, String.to_atom(m)}, {:atom, 1, String.to_atom(name)}}, []}

          Map.has_key?(globals, name) ->
            arity = Map.get(globals, name)

            if arity == 0 do
              {:atom, 1, String.to_atom(name)}
            else
              generate_curried_global(name, arity)
            end

          true ->
            {:atom, 1, String.to_atom(name)}
        end

      %AST.ExprApp{} = app ->
        {f, args} = collect_apps(app, [])
        erl_args = Enum.map(args, fn a -> generate_expr(a, bound, globals, current_mod) end)

        case f do
          %AST.ExprVar{name: name, module: m} ->
            current_mod_name = Atom.to_string(current_mod)
            arity = Map.get(globals, name)

            cond do
              MapSet.member?(bound, name) ->
                Enum.reduce(erl_args, {:var, 1, binder_to_erl_var(name)}, fn arg, acc ->
                  {:call, 1, acc, [arg]}
                end)

              m != nil and m != current_mod_name ->
                # Remote call (assume saturated for now, or handle partial)
                {:call, 1,
                 {:remote, 1, {:atom, 1, String.to_atom(m)}, {:atom, 1, String.to_atom(name)}},
                 erl_args}

              arity && length(args) == arity ->
                {:call, 1, {:atom, 1, String.to_atom(name)}, erl_args}

              arity && length(args) < arity ->
                generate_curried_global(name, arity) |> apply_partial(erl_args)

              true ->
                Enum.reduce(erl_args, {:atom, 1, String.to_atom(name)}, fn arg, acc ->
                  {:call, 1, acc, [arg]}
                end)
            end

          _ ->
            erl_f = generate_expr(f, bound, globals, current_mod)

            Enum.reduce(erl_args, erl_f, fn arg, acc ->
              {:call, 1, acc, [arg]}
            end)
        end

      %AST.ExprLam{binder: b, body: body} ->
        erl_arg = {:var, 1, binder_to_erl_var(b)}
        new_bound = MapSet.put(bound, b)
        erl_body = generate_expr(body, new_bound, globals, current_mod)
        {:fun, 1, {:clauses, [{:clause, 1, [erl_arg], [], [erl_body]}]}}

      %AST.ExprCase{expr: e, branches: branches} ->
        erl_e = generate_expr(e, bound, globals, current_mod)

        erl_branches =
          Enum.map(branches, fn {pat, body} ->
            erl_pat = generate_pattern(pat, globals)
            new_bound = MapSet.union(bound, MapSet.new(pat.args))
            erl_body = generate_expr(body, new_bound, globals, current_mod)
            {:clause, 1, [erl_pat], [], [erl_body]}
          end)

        {:case, 1, erl_e, erl_branches}

      _ ->
        {:atom, 1, :todo}
    end
  end

  defp apply_partial(curried, []), do: curried

  defp apply_partial(curried, [arg | rest]) do
    apply_partial({:call, 1, curried, [arg]}, rest)
  end

  defp generate_pattern(%AST.Pattern{name: name, args: args}, globals) do
    if Map.has_key?(globals, name) do
      erl_args = Enum.map(args, fn a -> {:var, 1, binder_to_erl_var(a)} end)

      if args == [] do
        {:atom, 1, String.to_atom(name)}
      else
        {:tuple, 1, [{:atom, 1, String.to_atom(name)} | erl_args]}
      end
    else
      # Fallback for remote constructors or variables
      # In the matchee, if it's not a local global, it might be a local variable or remote tag
      if args == [] do
        # Assume it's an atom tag (e.g. Z)
        {:atom, 1, String.to_atom(name)}
      else
        erl_args = Enum.map(args, fn a -> {:var, 1, binder_to_erl_var(a)} end)
        {:tuple, 1, [{:atom, 1, String.to_atom(name)} | erl_args]}
      end
    end
  end

  defp collect_apps(%AST.ExprApp{func: f, arg: a}, acc), do: collect_apps(f, [a | acc])
  defp collect_apps(f, acc), do: {f, acc}

  defp generate_curried_global(name, arity) do
    # Returns fun(A1) -> fun(A2) -> ... f(A1, A2, ...) end
    args = Enum.map(1..arity, fn i -> {:var, 1, String.to_atom("C#{i}")} end)
    body = {:call, 1, {:atom, 1, String.to_atom(name)}, args}

    Enum.reduce(Enum.reverse(args), body, fn arg, acc ->
      {:fun, 1, {:clauses, [{:clause, 1, [arg], [], [acc]}]}}
    end)
  end

  defp binder_to_erl_var(name) do
    # Erlang variables must be capitalized.
    name
    |> String.capitalize()
    |> String.to_atom()
  end

  defp type_arity(%AST.TypePi{codomain: c, implicit: false}), do: 1 + type_arity(c)
  defp type_arity(%AST.TypePi{codomain: c, implicit: true}), do: type_arity(c)
  defp type_arity(_), do: 0
end

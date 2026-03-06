defmodule Sigma.Typechecker.Env do
  # %{name => {type_val, value, origin_mod}}
  defstruct entries: %{},
            mod_name: ""
end

defmodule Sigma.Typechecker.State do
  defstruct next_meta: 0,
            # %{id => value}
            metas: %{},
            # %{id => type_val}
            meta_types: %{}
end

defmodule Sigma.Typechecker.Closure do
  defstruct [:binder, :body, :env]
end

defmodule Sigma.Typechecker.Neutral do
  # head is a name, args is a list of Values
  defstruct [:head, :args]
end

defmodule Sigma.Typechecker do
  @moduledoc """
  Core MLTT Typechecker for Sigma.
  Implements Normalization by Evaluation (NbE) and Unification.
  """
  alias Sigma.AST
  alias Sigma.Typechecker.{Env, State, Closure, Neutral}

  def build_env(%AST.Module{name: name, declarations: decls}, initial_env \\ %Env{}) do
    # Add primitives
    primitives = %{
      "Int" => {{:universe, 0}, {:neutral, %Neutral{head: "Int", args: []}}, "Builtin"}
    }

    env = %{initial_env | mod_name: name, entries: Map.merge(initial_env.entries, primitives)}

    Enum.reduce(decls, env, fn
      %AST.DeclTypeSignature{name: n, type: t}, acc ->
        type_val = eval(t, acc)
        %{acc | entries: Map.put(acc.entries, n, {type_val, nil, acc.mod_name})}

      %AST.DeclData{name: n, args: args, constructors: ctors}, acc ->
        ty_con_type = build_pi_type(args, {:universe, 0}, acc)

        acc2 = %{
          acc
          | entries:
              Map.put(
                acc.entries,
                n,
                {ty_con_type, {:neutral, %Neutral{head: n, args: []}}, acc.mod_name}
              )
        }

        Enum.reduce(ctors, acc2, fn %AST.DeclTypeSignature{name: cn, type: ct}, sub_acc ->
          # Abstract constructor over data parameters
          full_ct = wrap_implicit_pi(args, ct)
          ct_val = eval(full_ct, sub_acc)

          %{
            sub_acc
            | entries:
                Map.put(
                  sub_acc.entries,
                  cn,
                  {ct_val, {:neutral, %Neutral{head: cn, args: []}}, sub_acc.mod_name}
                )
          }
        end)

      %AST.DeclForeign{name: n, type: t}, acc ->
        type_val = eval(t, acc)
        %{acc | entries: Map.put(acc.entries, n, {type_val, :foreign})}

      _, acc ->
        acc
    end)
  end

  defp build_pi_type([], codomain_val, _env), do: codomain_val

  defp build_pi_type([_ | rest], codomain_val, env) do
    {:pi, "_", {:universe, 0},
     %Closure{binder: "_", body: build_pi_type(rest, codomain_val, env), env: env}, false}
  end

  def check_module(%AST.Module{name: mod_name, declarations: decls} = module, env) do
    state = %State{}
    mod_env = build_env(module, env)
    # Phase 0: Elaborate (replace holes with metas and resolve origins)
    {decls_elab, state} = elaborate_decls(mod_env, decls, state)

    Enum.reduce_while(decls_elab, {:ok, state}, fn
      %AST.DeclValue{name: n, expr: e}, {:ok, st} ->
        case Map.get(mod_env.entries, n) do
          {type_val, _, _} when not is_nil(type_val) ->
            case check(mod_env, st, e, type_val) do
              {:ok, st2} ->
                {:cont, {:ok, st2}}

              err ->
                {:halt, err}
            end

          nil ->
            {:halt, {:error, :missing_type_signature, n}}
        end

      %AST.DeclTypeSignature{}, acc ->
        {:cont, acc}

      %AST.DeclData{name: _n}, {:ok, st} ->
        # Type is already in env from build_env.
        # Here we could check if constructors are well-typed.
        {:cont, {:ok, st}}

      %AST.DeclForeign{}, acc ->
        {:cont, acc}
    end)
    |> case do
      {:ok, final_state} ->
        # Final substitution
        {decls_final, _} =
          Enum.map_reduce(decls_elab, final_state, fn
            %AST.DeclValue{expr: e} = d, st ->
              e_subst = subst(e, st)
              {%{d | expr: e_subst}, st}

            %AST.DeclForeign{type: t} = d, st ->
              {t_elab, st2} = elaborate(mod_env, t, st)
              {%{d | type: t_elab}, st2}

            %AST.DeclData{constructors: ctors} = d, st ->
              {ctors_elab, st2} =
                Enum.map_reduce(ctors, st, fn c, s ->
                  {c_elab, s2} = elaborate_decls(mod_env, [c], s)
                  {List.first(c_elab), s2}
                end)

              {%{d | constructors: ctors_elab}, st2}

            d, st ->
              {d, st}
          end)

        {:ok, %AST.Module{name: mod_name, declarations: decls_final}, final_state}

      err ->
        err
    end
  end

  defp elaborate_decls(env, decls, state) do
    Enum.map_reduce(decls, state, fn
      %AST.DeclValue{expr: e} = d, st ->
        {e_elab, st2} = elaborate(env, e, st)
        {%{d | expr: e_elab}, st2}

      %AST.DeclData{args: args, constructors: ctors} = d, st ->
        {args_elab, st2} =
          Enum.map_reduce(args, st, fn {n, t}, s ->
            {t2, s2} = elaborate(env, t, s)
            {{n, t2}, s2}
          end)

        {ctors_elab, st3} =
          Enum.map_reduce(ctors, st2, fn %AST.DeclTypeSignature{type: t} = c, s ->
            {t2, s2} = elaborate(env, t, s)
            {%{c | type: t2}, s2}
          end)

        {%{d | args: args_elab, constructors: ctors_elab}, st3}

      d, st ->
        {d, st}
    end)
  end

  def elaborate(env, expr, state) do
    case expr do
      %AST.ExprVar{name: n} ->
        case Map.get(env.entries, n) do
          {_, _, origin} -> {%AST.ExprVar{name: n, module: origin}, state}
          _ -> {expr, state}
        end

      %AST.TypeVar{name: n} ->
        case Map.get(env.entries, n) do
          {_, _, origin} -> {%AST.TypeVar{name: n, module: origin}, state}
          _ -> {expr, state}
        end

      %AST.TypeConstructor{name: n} ->
        # Type constructors also need origin tracking
        case Map.get(env.entries, n) do
          {_, _, origin} -> {%AST.TypeConstructor{name: n, module: origin}, state}
          _ -> {expr, state}
        end

      %AST.ExprHole{} ->
        id = state.next_meta
        state2 = %{state | next_meta: id + 1}
        {%AST.ExprMeta{id: id}, state2}

      %AST.ExprApp{func: f, arg: a} ->
        {f2, state2} = elaborate(env, f, state)
        {a2, state3} = elaborate(env, a, state2)
        {%AST.ExprApp{func: f2, arg: a2}, state3}

      %AST.ExprLam{binder: b, body: body} ->
        # We don't necessarily need to add the binder to Env for elaboration
        # because the binder is always local (module: nil).
        {body2, state2} = elaborate(env, body, state)
        {%AST.ExprLam{binder: b, body: body2}, state2}

      %AST.ExprCase{expr: e, branches: branches} ->
        {e2, state2} = elaborate(env, e, state)

        {branches2, state3} =
          Enum.map_reduce(branches, state2, fn {p, b}, s ->
            {b2, s2} = elaborate(env, b, s)
            {{p, b2}, s2}
          end)

        {%AST.ExprCase{expr: e2, branches: branches2}, state3}

      %AST.TypePi{name: n, domain: d, codomain: c, implicit: i} ->
        {d2, s2} = elaborate(env, d, state)
        {c2, s3} = elaborate(env, c, s2)
        {%AST.TypePi{name: n, domain: d2, codomain: c2, implicit: i}, s3}

      %AST.TypeApp{func: f, arg: a} ->
        {f2, state2} = elaborate(env, f, state)
        {a2, state3} = elaborate(env, a, state2)
        {%AST.TypeApp{func: f2, arg: a2}, state3}

      _ ->
        {expr, state}
    end
  end

  def subst(expr, state) do
    case expr do
      %AST.ExprMeta{id: id} ->
        case Map.get(state.metas, id) do
          nil -> expr
          val -> quote_val(val, 0, state)
        end

      %AST.ExprApp{func: f, arg: a} ->
        %AST.ExprApp{func: subst(f, state), arg: subst(a, state)}

      %AST.ExprLam{binder: b, body: body} ->
        %AST.ExprLam{binder: b, body: subst(body, state)}

      _ ->
        expr
    end
  end

  defp quote_val(val, level, state) do
    case force(val, state) do
      {:universe, l} ->
        %AST.TypeUniverse{level: l}

      {:pi, n, d, c, i} ->
        var = {:neutral, %Neutral{head: "v#{level}", args: []}}

        %AST.TypePi{
          name: n,
          domain: quote_val(d, level, state),
          codomain: quote_val(apply_closure(c, var), level + 1, state),
          implicit: i
        }

      {:lam, %Closure{binder: b, body: body}} ->
        # This is tricky because we might need to recreate the expression from closure.
        # Minimalist: we just return the body if it's already an AST or similar.
        # But wait, our 'Value' is not AST.
        # For codegen, we usually only care about literals and applications.
        # If we have a solved lambda, we might need a better 'Value' representation or a way to quote it back.
        # Wait, body in Closure is AST
        %AST.ExprLam{binder: b, body: subst(body, state)}

      {:literal, v} ->
        %AST.ExprLiteral{value: v}

      {:neutral, %Neutral{head: h, args: args}} ->
        head_expr =
          case h do
            {:meta, id} -> %AST.ExprMeta{id: id}
            name when is_binary(name) -> %AST.ExprVar{name: name}
          end

        Enum.reduce(args, head_expr, fn arg, acc ->
          %AST.ExprApp{func: acc, arg: quote_val(arg, level, state)}
        end)

      {:meta, id} ->
        %AST.ExprMeta{id: id}
    end
  end

  # --- Evaluation ---

  def eval(expr, env, state \\ %State{}) do
    case expr do
      %AST.ExprVar{name: n} ->
        case Map.get(env.entries, n) do
          {_type, val, _mod} when not is_nil(val) -> val
          _ -> {:neutral, %Neutral{head: n, args: []}}
        end

      %AST.TypeVar{name: n} ->
        case Map.get(env.entries, n) do
          {_type, val, _mod} when not is_nil(val) -> val
          _ -> {:neutral, %Neutral{head: n, args: []}}
        end

      %AST.ExprApp{func: f, arg: a} ->
        apply_val(eval(f, env, state), eval(a, env, state), state)

      %AST.TypeApp{func: f, arg: a} ->
        apply_val(eval(f, env, state), eval(a, env, state), state)

      %AST.ExprLam{binder: b, body: body} ->
        {:lam, %Closure{binder: b, body: body, env: env}}

      %AST.TypePi{name: n, domain: d, codomain: c, implicit: i} ->
        {:pi, n, eval(d, env, state), %Closure{binder: n, body: c, env: env}, i}

      %AST.TypeUniverse{level: l} ->
        {:universe, l}

      %AST.ExprLiteral{value: v} ->
        {:literal, v}

      %AST.ExprAnn{expr: e} ->
        eval(e, env, state)

      %AST.TypeConstructor{name: n} ->
        {:neutral, %Neutral{head: n, args: []}}

      %AST.TypeSigma{name: n, domain: d, codomain: c} ->
        {:sigma, n, eval(d, env, state), %Closure{binder: n, body: c, env: env}}

      %AST.TypeId{left: l, right: r, type: t} ->
        {:id, eval(l, env, state), eval(r, env, state), eval(t, env, state)}

      %AST.ExprPair{left: l, right: r} ->
        {:pair, eval(l, env, state), eval(r, env, state)}

      %AST.ExprRefl{expr: e} ->
        {:refl, eval(e, env, state)}

      %AST.ExprFst{expr: e} ->
        case eval(e, env, state) do
          {:pair, l, _r} -> l
          {:neutral, n} -> {:neutral, %Neutral{head: {:fst, n.head}, args: n.args}}
          other -> {:neutral, %Neutral{head: {:fst, other}, args: []}}
        end

      %AST.ExprSnd{expr: e} ->
        case eval(e, env, state) do
          {:pair, _l, r} -> r
          {:neutral, n} -> {:neutral, %Neutral{head: {:snd, n.head}, args: n.args}}
          other -> {:neutral, %Neutral{head: {:snd, other}, args: []}}
        end

      %AST.ExprMeta{id: id} ->
        case Map.get(state.metas, id) do
          nil -> {:meta, id}
          val -> val
        end

      _ ->
        {:error, :unsupported_eval, expr}
    end
  end

  defp wrap_implicit_pi([], type), do: type

  defp wrap_implicit_pi([{name, domain} | rest], type) do
    %AST.TypePi{
      name: name,
      domain: domain,
      codomain: wrap_implicit_pi(rest, type),
      implicit: true
    }
  end

  defp apply_val({:lam, %Closure{binder: b, body: body, env: env}}, arg, _state) do
    new_env = %{env | entries: Map.put(env.entries, b, {nil, arg, nil})}
    # Note: evaluation doesn't solve metas, so we use empty state or current
    eval(body, new_env)
  end

  defp apply_val({:neutral, %Neutral{head: h, args: args}}, arg, _state) do
    {:neutral, %Neutral{head: h, args: args ++ [arg]}}
  end

  defp apply_val({:meta, id}, arg, state) do
    case Map.get(state.metas, id) do
      # Or some representation for meta application
      nil -> {:neutral, %Neutral{head: {:meta, id}, args: [arg]}}
      val -> apply_val(val, arg, state)
    end
  end

  # --- Unification ---

  def unify(v1, v2, level, state) do
    v1 = force(v1, state)
    v2 = force(v2, state)

    case {v1, v2} do
      # Subtyping
      {{:universe, l1}, {:universe, l2}} when l1 <= l2 ->
        {:ok, state}

      {{:pi, _, d1, c1, i1}, {:pi, _, d2, c2, i2}} when i1 == i2 ->
        with {:ok, state2} <- unify(d1, d2, level, state) do
          var = {:neutral, %Neutral{head: "v#{level}", args: []}}
          unify(apply_closure(c1, var), apply_closure(c2, var), level + 1, state2)
        end

      {{:lam, _}, {:lam, _}} ->
        # For now, we don't do extensionality for lambdas in unification
        {:ok, state}

      {{:sigma, _, d1, c1}, {:sigma, _, d2, c2}} ->
        with {:ok, state2} <- unify(d1, d2, level, state) do
          var = {:neutral, %Neutral{head: "v#{level}", args: []}}
          unify(apply_closure(c1, var), apply_closure(c2, var), level + 1, state2)
        end

      {{:id, l1, r1, t1}, {:id, l2, r2, t2}} ->
        with {:ok, state2} <- unify(t1, t2, level, state),
             {:ok, state3} <- unify(l1, l2, level, state2) do
          unify(r1, r2, level, state3)
        end

      {{:pair, l1, r1}, {:pair, l2, r2}} ->
        with {:ok, state2} <- unify(l1, l2, level, state) do
          unify(r1, r2, level, state2)
        end

      {{:refl, e1}, {:refl, e2}} ->
        unify(e1, e2, level, state)

      {{:meta, id1}, {:meta, id2}} when id1 == id2 ->
        {:ok, state}

      {{:meta, id}, _} ->
        solve(id, v2, state)

      {_, {:meta, id}} ->
        solve(id, v1, state)

      {{:neutral, %Neutral{head: h, args: a1}}, {:neutral, %Neutral{head: h, args: a2}}}
      when h == h and length(a1) == length(a2) ->
        Enum.reduce_while(Enum.zip(a1, a2), {:ok, state}, fn {x, y}, {:ok, st} ->
          case unify(x, y, level, st) do
            {:ok, st2} -> {:cont, {:ok, st2}}
            err -> {:halt, err}
          end
        end)

      _ ->
        if v1 == v2 do
          {:ok, state}
        else
          {:error, :unification_failed, {v1, v2}}
        end
    end
  end

  defp insert_implicits(env, state, {:pi, _, domain, codomain, true}) do
    # Implicit Pi: insert a meta-variable and recurse
    id = state.next_meta
    state2 = %{state | next_meta: id + 1, meta_types: Map.put(state.meta_types, id, domain)}
    meta_val = {:meta, id}
    insert_implicits(env, state2, apply_closure(codomain, meta_val))
  end

  defp insert_implicits(_env, state, type) do
    {:ok, type, state}
  end

  defp force({:meta, id} = v, state) do
    case Map.get(state.metas, id) do
      nil -> v
      val -> force(val, state)
    end
  end

  defp force(v, _), do: v

  defp solve(id, val, state) do
    # check for cycles/occurs check
    if occurs_check(id, val) do
      {:error, :occurs_check_failed, id}
    else
      {:ok, %{state | metas: Map.put(state.metas, id, val)}}
    end
  end

  defp occurs_check(id, val) do
    case val do
      {:meta, id2} -> id == id2
      {:neutral, %Neutral{args: args}} -> Enum.any?(args, &occurs_check(id, &1))
      {:pi, _, d, c, _} -> occurs_check(id, d) or occurs_check(id, c)
      _ -> false
    end
  end

  defp apply_closure(%Closure{binder: b, body: body, env: env}, arg) do
    new_env = %{env | entries: Map.put(env.entries, b, {nil, arg, nil})}
    eval(body, new_env)
  end

  defp bind_pattern_vars(env, state, pat, matchee_type) do
    case Map.get(env.entries, pat.name) do
      {ctor_type, _, _} ->
        # Walk down the ctor_type (Pi) and bind pat.args to domain types
        do_bind_pattern_vars(env, state, pat.args, ctor_type)

      nil ->
        # If pat.name is not in env, it's a catch-all variable (if no args)
        if pat.args == [] do
          {:ok,
           %{
             env
             | entries:
                 Map.put(
                   env.entries,
                   pat.name,
                   {matchee_type, {:neutral, %Neutral{head: pat.name, args: []}}, nil}
                 )
           }, state}
        else
          {:error, :unbound_constructor, pat.name}
        end
    end
  end

  defp do_bind_pattern_vars(env, state, [], _ctor_type), do: {:ok, env, state}

  defp do_bind_pattern_vars(env, state, args, {:pi, _, domain, codomain, true}) do
    # Skip implicit Pi: insert a meta-variable and recurse
    id = state.next_meta
    state2 = %{state | next_meta: id + 1, meta_types: Map.put(state.meta_types, id, domain)}
    meta_val = {:meta, id}
    do_bind_pattern_vars(env, state2, args, apply_closure(codomain, meta_val))
  end

  defp do_bind_pattern_vars(env, state, [arg_name | rest_args], {:pi, _, domain, codomain, false}) do
    new_env = %{
      env
      | entries:
          Map.put(
            env.entries,
            arg_name,
            {domain, {:neutral, %Neutral{head: arg_name, args: []}}, nil}
          )
    }

    next_type = apply_closure(codomain, {:neutral, %Neutral{head: arg_name, args: []}})
    do_bind_pattern_vars(new_env, state, rest_args, next_type)
  end

  defp do_bind_pattern_vars(_env, _state, _args, _other), do: {:error, :too_many_pattern_args}

  # --- Typechecking ---

  def check(env, state, expr, expected_type) do
    expected_type = force(expected_type, state)

    case {expr, expected_type} do
      {%AST.ExprLam{binder: b, body: body}, {:pi, _, domain, codomain, false}} ->
        new_env = %{
          env
          | entries:
              Map.put(env.entries, b, {domain, {:neutral, %Neutral{head: b, args: []}}, nil})
        }

        check(
          new_env,
          state,
          body,
          apply_closure(codomain, {:neutral, %Neutral{head: b, args: []}})
        )

      {term, {:pi, _n, domain, codomain, true}} ->
        # Implicit Pi.
        # For a minimalist version, we always insert a meta if the term is NOT explicitly binding it.
        # But wait, if it's a DeclValue, we should probably wrap it.
        # For now, let's try to bind it automatically if we are checking a definition?
        # Actually, let's use the Insert Meta strategy but allow it to be solved.

        id = state.next_meta
        state2 = %{state | next_meta: id + 1, meta_types: Map.put(state.meta_types, id, domain)}
        meta_val = {:meta, id}
        check(env, state2, term, apply_closure(codomain, meta_val))

      {%AST.ExprCase{expr: e, branches: branches}, _} ->
        case infer(env, state, e) do
          {:ok, matchee_type, state2} ->
            Enum.reduce_while(branches, {:ok, state2}, fn {pat, body}, {:ok, st} ->
              case bind_pattern_vars(env, st, pat, matchee_type) do
                {:ok, new_env, state3} ->
                  case check(new_env, state3, body, expected_type) do
                    {:ok, state4} -> {:cont, {:ok, state4}}
                    err -> {:halt, err}
                  end

                err ->
                  {:halt, err}
              end
            end)

          err ->
            err
        end

      {%AST.ExprPair{left: l, right: r}, _} ->
        case force(expected_type, state) do
          {:sigma, _n, domain, codomain} ->
            case check(env, state, l, domain) do
              {:ok, state2} ->
                v_l = eval(l, env, state2)
                check(env, state2, r, apply_closure(codomain, v_l))

              err ->
                err
            end

          other ->
            {:error, :expected_sigma_type, other}
        end

      {%AST.ExprRefl{expr: e}, _} ->
        case force(expected_type, state) do
          {:id, left, right, type} ->
            case check(env, state, e, type) do
              {:ok, state2} ->
                v_e = eval(e, env, state2)

                case unify(left, v_e, 0, state2) do
                  {:ok, state3} -> unify(right, v_e, 0, state3)
                  err -> err
                end

              err ->
                err
            end

          other ->
            {:error, :expected_id_type, other}
        end

      _ ->
        case infer(env, state, expr) do
          {:ok, inferred_type, state2} ->
            unify(inferred_type, expected_type, 0, state2)

          err ->
            err
        end
    end
  end

  def infer(env, state, expr) do
    case expr do
      %AST.ExprVar{name: n} ->
        case Map.get(env.entries, n) do
          {type, _val, _origin} when not is_nil(type) -> {:ok, type, state}
          _ -> {:error, :unbound_variable, n}
        end

      %AST.TypeVar{name: n} ->
        case Map.get(env.entries, n) do
          {type, _val, _origin} when not is_nil(type) -> {:ok, type, state}
          _ -> {:error, :unbound_variable, n}
        end

      %AST.ExprApp{func: f, arg: a} ->
        case infer(env, state, f) do
          {:ok, f_type, state2} ->
            case insert_implicits(env, state2, f_type) do
              {:ok, {:pi, _n, domain, codomain, false}, state3} ->
                case check(env, state3, a, domain) do
                  {:ok, state4} -> {:ok, apply_closure(codomain, eval(a, env, state4)), state4}
                  err -> err
                end

              {:ok, other, _} ->
                {:error, :not_a_function, other}

              err ->
                err
            end

          err ->
            err
        end

      %AST.TypeApp{func: f, arg: a} ->
        case infer(env, state, f) do
          {:ok, f_type, state2} ->
            case insert_implicits(env, state2, f_type) do
              {:ok, {:pi, _n, domain, codomain, false}, state3} ->
                case check(env, state3, a, domain) do
                  {:ok, state4} -> {:ok, apply_closure(codomain, eval(a, env, state4)), state4}
                  err -> err
                end

              {:ok, other, _} ->
                {:error, :not_a_function, other}

              err ->
                err
            end

          err ->
            err
        end

      %AST.TypePi{domain: d, codomain: c, name: n} ->
        case infer(env, state, d) do
          {:ok, {:universe, l1}, state2} ->
            v_d = eval(d, env, state2)

            new_env = %{
              env
              | entries:
                  Map.put(env.entries, n, {v_d, {:neutral, %Neutral{head: n, args: []}}, nil})
            }

            case infer(new_env, state2, c) do
              {:ok, {:universe, l2}, state3} -> {:ok, {:universe, max(l1, l2)}, state3}
              err -> err
            end

          {:ok, _, _} ->
            {:error, :domain_not_a_type, d}

          err ->
            err
        end

      %AST.TypeUniverse{level: l} ->
        {:ok, {:universe, l + 1}, state}

      %AST.ExprAnn{expr: e, type: t} ->
        type_val = eval(t, env, state)

        case check(env, state, e, type_val) do
          {:ok, state2} -> {:ok, type_val, state2}
          err -> err
        end

      %AST.ExprMeta{id: id} ->
        case Map.get(state.meta_types, id) do
          nil ->
            # Create a meta-variable for the type
            type_id = state.next_meta

            state2 = %{
              state
              | next_meta: type_id + 1,
                meta_types: Map.put(state.meta_types, id, {:meta, type_id})
            }

            {:ok, {:meta, type_id}, state2}

          type ->
            {:ok, type, state}
        end

      %AST.ExprLiteral{value: _, type: t} ->
        {:ok, eval(t, env, state), state}

      %AST.TypeSigma{name: n, domain: d, codomain: c} ->
        case infer(env, state, d) do
          {:ok, {:universe, l1}, state2} ->
            v_d = eval(d, env, state2)

            new_env = %{
              env
              | entries:
                  Map.put(env.entries, n, {v_d, {:neutral, %Neutral{head: n, args: []}}, nil})
            }

            case infer(new_env, state2, c) do
              {:ok, {:universe, l2}, state3} -> {:ok, {:universe, max(l1, l2)}, state3}
              err -> err
            end

          err ->
            err
        end

      %AST.TypeId{left: l, right: r, type: t} ->
        case infer(env, state, t) do
          {:ok, {:universe, _}, state2} ->
            v_t = eval(t, env, state2)

            case check(env, state2, l, v_t) do
              {:ok, state3} ->
                case check(env, state3, r, v_t) do
                  {:ok, state4} -> {:ok, {:universe, 0}, state4}
                  err -> err
                end

              err ->
                err
            end

          err ->
            err
        end

      %AST.ExprFst{expr: e} ->
        case infer(env, state, e) do
          {:ok, {:sigma, _n, domain, _codomain}, state2} -> {:ok, domain, state2}
          {:ok, other, _} -> {:error, :not_a_sigma_type, other}
          err -> err
        end

      %AST.ExprSnd{expr: e} ->
        case infer(env, state, e) do
          {:ok, {:sigma, _n, _domain, codomain}, state2} ->
            {:ok, apply_closure(codomain, eval(%AST.ExprFst{expr: e}, env, state2)), state2}

          {:ok, other, _} ->
            {:error, :not_a_sigma_type, other}

          err ->
            err
        end

      %AST.ExprRefl{expr: e} ->
        case infer(env, state, e) do
          {:ok, t, state2} ->
            v_e = eval(e, env, state2)
            {:ok, {:id, v_e, v_e, t}, state2}

          err ->
            err
        end

      %AST.ExprCase{expr: e, branches: branches} ->
        case infer(env, state, e) do
          {:ok, matchee_type, state2} ->
            case branches do
              [{pat, first_body} | _] ->
                case bind_pattern_vars(env, state2, pat, matchee_type) do
                  {:ok, first_env, state3} ->
                    case infer(first_env, state3, first_body) do
                      {:ok, return_type, state4} ->
                        Enum.reduce_while(branches, {:ok, state4}, fn {p, b}, {:ok, s} ->
                          case bind_pattern_vars(env, s, p, matchee_type) do
                            {:ok, b_env, s2} ->
                              case check(b_env, s2, b, return_type) do
                                {:ok, s3} -> {:cont, {:ok, s3}}
                                err -> {:halt, err}
                              end

                            err ->
                              {:halt, err}
                          end
                        end)
                        |> case do
                          {:ok, final_state} -> {:ok, return_type, final_state}
                          err -> err
                        end

                      err ->
                        err
                    end

                  err ->
                    err
                end

              [] ->
                {:error, :empty_case}
            end

          err ->
            err
        end

      _ ->
        {:error, :inference_failed, expr}
    end
  end
end

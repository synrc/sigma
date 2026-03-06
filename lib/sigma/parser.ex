defmodule Sigma.Parser do
  alias Sigma.AST

  def parse(tokens) do
    case parse_module(tokens) do
      {:ok, module, []} -> {:ok, module}
      {:ok, module, _rest} -> {:ok, module}
      err -> err
    end
  end

  defp parse_module([{:module, _, _} | rest]) do
    case parse_module_name(rest, "") do
      {:ok, name, [{:where, _, _} | rest2]} ->
        {imports, rest3} = parse_imports(rest2, [])

        case parse_decls(rest3, []) do
          {:ok, decls, rest4} ->
            {:ok, %AST.Module{name: name, imports: imports, declarations: decls}, rest4}

          err ->
            err
        end

      {:ok, _name, _rest} ->
        {:error, :missing_where_in_module_decl}

      err ->
        err
    end
  end

  defp parse_module(tokens), do: {:error, :invalid_module, tokens}

  defp parse_imports([{:import, _, _} | rest], acc) do
    case parse_module_name(rest, "") do
      {:ok, name, rest2} ->
        case rest2 do
          [{:as, _, _}, {:proper_name, _, _, alias_name} | rest3] ->
            parse_imports(rest3, [%AST.DeclImport{module: name, alias: alias_name} | acc])

          _ ->
            parse_imports(rest2, [%AST.DeclImport{module: name} | acc])
        end

      _ ->
        {Enum.reverse(acc), rest}
    end
  end

  defp parse_imports(tokens, acc), do: {Enum.reverse(acc), tokens}

  defp parse_module_name([{:proper_name, _, _, name} | rest], acc) do
    new_acc = if acc == "", do: name, else: acc <> "." <> name

    case rest do
      [{:dot, _, _}, {:proper_name, _, _, _} | _] ->
        [{:dot, _, _} | rest2] = rest
        parse_module_name(rest2, new_acc)

      _ ->
        {:ok, new_acc, rest}
    end
  end

  defp parse_module_name(_, _), do: {:error, :invalid_module_name}

  defp parse_decls([], acc), do: {:ok, Enum.reverse(acc), []}

  defp parse_decls([{:semicolon, _, _} | rest], acc), do: parse_decls(rest, acc)

  defp parse_decls(tokens, acc) do
    case parse_decl(tokens) do
      {:ok, decl, rest} ->
        case rest do
          [{:semicolon, _, _} | rest2] -> parse_decls(rest2, [decl | acc])
          _ -> parse_decls(rest, [decl | acc])
        end

      {:error, _reason, _rest} ->
        {:ok, Enum.reverse(acc), tokens}
    end
  end

  defp parse_decl([{tag, _, _, name}, {:colon, _, _} | rest])
       when tag in [:var_ident, :proper_name] do
    case parse_type(rest) do
      {:ok, type, rest2} -> {:ok, %AST.DeclTypeSignature{name: name, type: type}, rest2}
      err -> err
    end
  end

  defp parse_decl([{tag, _, _, name}, {:=, _, _} | rest])
       when tag in [:var_ident, :proper_name] do
    case parse_expr(rest) do
      {:ok, expr, rest2} -> {:ok, %AST.DeclValue{name: name, expr: expr}, rest2}
      err -> err
    end
  end

  defp parse_decl([{:foreign_kw, _, _}, {tag, _, _, name}, {:colon, _, _} | rest])
       when tag in [:var_ident, :proper_name] do
    case parse_type(rest) do
      {:ok, type, rest2} ->
        {:ok, %AST.DeclForeign{name: name, type: type}, rest2}

      err ->
        err
    end
  end

  defp parse_decl([{:data_kw, _, col}, {tag, _, _, name}, {:colon, _, _} | rest])
       when tag in [:var_ident, :proper_name] do
    case parse_type(rest) do
      {:ok, kind, [{:where, _, _} | rest2]} ->
        args = extract_data_args(kind)

        case parse_constructors(rest2, [], col) do
          {:ok, ctors, rest3} ->
            {:ok, %AST.DeclData{name: name, args: args, constructors: ctors}, rest3}

          err ->
            err
        end

      err ->
        err
    end
  end

  defp parse_decl([{:type_kw, _, _}, {tag, _, _, name}, {:=, _, _} | rest])
       when tag in [:var_ident, :proper_name] do
    case parse_type(rest) do
      {:ok, type, rest2} -> {:ok, %AST.DeclTypeAlias{name: name, type: type}, rest2}
      err -> err
    end
  end

  defp parse_decl(_) do
    {:error, :invalid_declaration, []}
  end

  # --- Type Parsing ---

  defp parse_type(tokens) do
    case tokens do
      [{:left_brace, _, _}, {tag, _, _, name}, {:colon, _, _} | rest]
      when tag in [:var_ident, :proper_name] ->
        case parse_type(rest) do
          {:ok, domain, [{:right_brace, _, _}, {:arrow, _, _} | rest2]} ->
            case parse_type(rest2) do
              {:ok, codomain, rest3} ->
                {:ok, %AST.TypePi{name: name, domain: domain, codomain: codomain, implicit: true},
                 rest3}

              err ->
                err
            end

          err ->
            err
        end

      [{:left_paren, _, _}, {tag, _, _, name}, {:colon, _, _} | rest]
      when tag in [:var_ident, :proper_name] ->
        case parse_type(rest) do
          {:ok, domain, [{:right_paren, _, _}, {:arrow, _, _} | rest2]} ->
            case parse_type(rest2) do
              {:ok, codomain, rest3} ->
                {:ok, %AST.TypePi{name: name, domain: domain, codomain: codomain}, rest3}

              err ->
                err
            end

          err ->
            err
        end

      _ ->
        case parse_type_atom_or_app(tokens) do
          {:ok, t, [{:arrow, _, _} | rest]} ->
            case parse_type(rest) do
              {:ok, t2, rest2} ->
                # Non-dependent Pi type
                {:ok, %AST.TypePi{name: "_", domain: t, codomain: t2}, rest2}

              err ->
                err
            end

          res ->
            res
        end
    end
  end

  defp parse_type_atom_or_app(tokens) do
    case parse_type_atom(tokens) do
      {:ok, t, rest} -> parse_type_app_tail(t, rest)
      err -> err
    end
  end

  defp parse_type_atom([{:var_ident, _, _, name} | rest]),
    do: {:ok, %AST.TypeVar{name: name}, rest}

  defp parse_type_atom([{:proper_name, _, _, name} | rest]),
    do: {:ok, %AST.TypeVar{name: name}, rest}

  defp parse_type_atom([{:left_paren, _, _} | rest]) do
    case parse_type(rest) do
      {:ok, t, [{:right_paren, _, _} | rest2]} -> {:ok, t, rest2}
      err -> err
    end
  end

  defp parse_type_atom([{:type_kw, _, _} | rest]),
    do: {:ok, %AST.TypeUniverse{level: 0}, rest}

  defp parse_type_atom(tokens), do: {:error, :invalid_type_atom, tokens}

  defp parse_type_app_tail(f, tokens) do
    if starts_new_type_item?(tokens) do
      {:ok, f, tokens}
    else
      case parse_type_atom(tokens) do
        {:ok, arg, rest} -> parse_type_app_tail(%AST.TypeApp{func: f, arg: arg}, rest)
        _ -> {:ok, f, tokens}
      end
    end
  end

  # --- Expression Parsing ---

  defp parse_expr(tokens, base_col \\ 0) do
    case parse_expr_atom(tokens) do
      {:ok, e, rest} -> parse_expr_app_tail(e, rest, base_col)
      err -> err
    end
  end

  defp parse_expr_atom([{:var_ident, _, _, name} | rest]),
    do: {:ok, %AST.ExprVar{name: name}, rest}

  defp parse_expr_atom([{:proper_name, _, _, name} | rest]),
    do: {:ok, %AST.ExprVar{name: name}, rest}

  defp parse_expr_atom([{:number, _, _, val} | rest]),
    do: {:ok, %AST.ExprLiteral{value: val, type: %AST.TypeConstructor{name: "Int"}}, rest}

  defp parse_expr_atom([{:float, _, _, val} | rest]),
    do: {:ok, %AST.ExprVar{name: val}, rest}

  defp parse_expr_atom([{:string, _, _, val} | rest]),
    do: {:ok, %AST.ExprVar{name: val}, rest}

  defp parse_expr_atom([{:backslash, _, _}, {:var_ident, _, _, binder}, {:arrow, _, col} | rest]) do
    case parse_expr(rest, col) do
      {:ok, body, rest2} -> {:ok, %AST.ExprLam{binder: binder, body: body}, rest2}
      err -> err
    end
  end

  defp parse_expr_atom([{:left_paren, _, _} | rest]) do
    case parse_expr(rest, 0) do
      {:ok, e, [{:right_paren, _, _} | rest2]} -> {:ok, e, rest2}
      err -> err
    end
  end

  defp parse_expr_atom([{:hole, _, _, name} | rest]),
    do: {:ok, %AST.ExprHole{name: name}, rest}

  defp parse_expr_atom([{:type_kw, _, _} | rest]),
    do: {:ok, %AST.TypeUniverse{level: 0}, rest}

  defp parse_expr_atom([{:case_kw, _, _} | rest]) do
    case parse_expr(rest, 0) do
      {:ok, val, [{:of_kw, _, _} | rest2]} ->
        case parse_branches(rest2, []) do
          {:ok, branches, rest3} ->
            {:ok, %AST.ExprCase{expr: val, branches: branches}, rest3}

          err ->
            err
        end

      err ->
        err
    end
  end

  defp parse_expr_atom(tokens), do: {:error, :invalid_expr_atom, tokens}

  defp parse_expr_app_tail(f, tokens, base_col) do
    if starts_new_expr_item?(tokens, base_col) do
      {:ok, f, tokens}
    else
      case parse_expr_atom(tokens) do
        {:ok, arg, rest} -> parse_expr_app_tail(%AST.ExprApp{func: f, arg: arg}, rest, base_col)
        _ -> {:ok, f, tokens}
      end
    end
  end

  defp starts_new_type_item?(tokens) do
    case tokens do
      [{_tag, _, _, _}, {:colon, _, _} | _] -> true
      [{_tag, _, _, _}, {:=, _, _} | _] -> true
      [{:where, _, _} | _] -> true
      [{:data_kw, _, _} | _] -> true
      [{:foreign_kw, _, _} | _] -> true
      _ -> false
    end
  end

  defp starts_new_expr_item?(tokens, base_col) do
    case tokens do
      [{_tag, _, col, _} | _] when col <= base_col -> true
      [{_tag, _, _, _}, {:arrow, _, _, _} | _] -> true
      [{_tag, _, _, _}, {_tag2, _, _, _}, {:arrow, _, _, _} | _] -> true
      [{_tag, _, _, _}, {:colon, _, _} | _] -> true
      [{_tag, _, _, _}, {:=, _, _} | _] -> true
      [{:where, _, _} | _] -> true
      [{:data_kw, _, _} | _] -> true
      [{:foreign_kw, _, _} | _] -> true
      _ -> false
    end
  end

  defp extract_data_args(%AST.TypePi{name: n, domain: d, codomain: c}) do
    [{n, d} | extract_data_args(c)]
  end

  defp extract_data_args(_), do: []

  defp parse_constructors([{tag, _, col, _} | _] = ts, acc, base_col)
       when tag in [:var_ident, :proper_name] and col > base_col do
    case parse_decl(ts) do
      {:ok, %AST.DeclTypeSignature{} = sig, rest} ->
        parse_constructors(rest, acc ++ [sig], base_col)

      _ ->
        {:ok, acc, ts}
    end
  end

  defp parse_constructors(tokens, acc, _base_col), do: {:ok, acc, tokens}

  defp parse_branches(tokens, acc) do
    case parse_pattern(tokens) do
      {:ok, pat, [{:arrow, _, col} | rest]} ->
        case parse_expr(rest, col) do
          {:ok, body, rest2} ->
            parse_branches(rest2, acc ++ [{pat, body}])

          err ->
            err
        end

      _ ->
        {:ok, acc, tokens}
    end
  end

  defp parse_pattern(tokens) do
    case tokens do
      [{tag, _, _, name} | rest] when tag in [:var_ident, :proper_name] ->
        {args, rest2} = collect_pattern_args(rest, [])
        {:ok, %AST.Pattern{name: name, args: args}, rest2}

      _ ->
        {:error, :invalid_pattern, tokens}
    end
  end

  defp collect_pattern_args(tokens, acc) do
    case tokens do
      [{tag, _, _, name} | rest] when tag in [:var_ident, :proper_name] ->
        case rest do
          [{:arrow, _, _} | _] ->
            {acc ++ [name], rest}

          [{tag2, _, _, _} | _] when tag2 in [:var_ident, :proper_name] ->
            collect_pattern_args(rest, acc ++ [name])

          _ ->
            {acc ++ [name], rest}
        end

      _ ->
        {acc, tokens}
    end
  end
end

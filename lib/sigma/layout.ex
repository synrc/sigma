defmodule Sigma.Layout do
  @moduledoc """
  Minimalist layout resolver for Sigma.
  Injects semicolons when line changes and indentation is same.
  """

  def resolve(tokens) do
    do_resolve(tokens, [])
  end

  defp do_resolve([], acc), do: Enum.reverse(acc)

  defp do_resolve([t1, t2 | rest], acc) do
    line1 = elem(t1, 1)
    line2 = elem(t2, 1)
    col1 = elem(t1, 2)
    col2 = elem(t2, 2)

    if line2 > line1 and col2 <= col1 do
      # Potential new declaration on new line with same or less indentation
      # Inject semicolon AFTER t1
      do_resolve([t2 | rest], [{:semicolon, line1, col1 + 1}, t1 | acc])
    else
      do_resolve([t2 | rest], [t1 | acc])
    end
  end

  defp do_resolve([t | rest], acc), do: do_resolve(rest, [t | acc])
end

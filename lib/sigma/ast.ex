defmodule Sigma.AST do
  @moduledoc """
  Abstract Syntax Tree structures for the Sigma compiler.
  """

  defmodule Module do
    defstruct [:name, :imports, :declarations]
  end

  defmodule DeclValue do
    defstruct [:name, :expr]
  end

  defmodule DeclTypeSignature do
    defstruct [:name, :type]
  end

  defmodule DeclData do
    defstruct [:name, :args, :constructors]
  end

  defmodule DeclForeign do
    defstruct [:name, :type]
  end

  defmodule DeclImport do
    defstruct [:module, :alias]
  end

  defmodule DeclTypeAlias do
    defstruct [:name, :type]
  end

  defmodule ExprLiteral do
    defstruct [:value, :type]
  end

  defmodule ExprVar do
    defstruct [:name, :module]
  end

  defmodule ExprApp do
    defstruct [:func, :arg]
  end

  defmodule ExprLam do
    defstruct [:binder, :body, :type]
  end

  defmodule TypePi do
    defstruct [:name, :domain, :codomain, implicit: false]
  end

  defmodule TypeUniverse do
    # Type 0, Type 1, etc.
    defstruct [:level]
  end

  defmodule ExprCase do
    # branches: [{Pattern.t(), expr}]
    defstruct [:expr, :branches]
  end

  defmodule Pattern do
    # name: String.t, args: [String.t]
    defstruct [:name, :args]
  end

  defmodule ExprMeta do
    defstruct [:id]
  end

  defmodule ExprHole do
    # ?hole
    defstruct [:name]
  end

  defmodule ExprAnn do
    @moduledoc "Anointed expression: expr : type"
    defstruct [:expr, :type]
  end

  # For now, we keep TypeVar/TCon/TApp but they might overlap with ExprVar/ExprApp
  defmodule TypeVar do
    defstruct [:name, :module]
  end

  defmodule TypeConstructor do
    defstruct [:name, :module]
  end

  defmodule TypeApp do
    defstruct [:func, :arg]
  end

  defmodule TypeArrow do
    defstruct [:domain, :codomain]
  end

  defmodule TypeSigma do
    defstruct [:name, :domain, :codomain]
  end

  defmodule TypeId do
    defstruct [:left, :right, :type]
  end

  defmodule ExprPair do
    defstruct [:left, :right]
  end

  defmodule ExprRefl do
    defstruct [:expr]
  end

  defmodule ExprFst do
    defstruct [:expr]
  end

  defmodule ExprSnd do
    defstruct [:expr]
  end

  defmodule ExprEqElim do
    @moduledoc "Identity eliminator (J rule)"
    defstruct [:type, :refl_case, :eq_expr]
  end
end

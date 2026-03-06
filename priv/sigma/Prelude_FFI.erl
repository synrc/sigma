-module('Prelude_FFI').
-export([plus_int/2, minus_int/2, multiply_int/2]).

plus_int(A, B) when is_integer(A), is_integer(B) -> A + B.
minus_int(A, B) when is_integer(A), is_integer(B) -> A - B.
multiply_int(A, B) when is_integer(A), is_integer(B) -> A * B.

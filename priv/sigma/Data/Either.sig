module Data.Either where

data Either : (a : Type) -> (b : Type) -> Type where
  Left  : a -> Either a b
  Right : b -> Either a b

either : {a : Type} -> {b : Type} -> {c : Type} -> (a -> c) -> (b -> c) -> Either a b -> c
either = \f -> \g -> \e -> case e of
  Left x  -> f x
  Right y -> g y

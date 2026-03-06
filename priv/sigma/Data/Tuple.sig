module Data.Tuple where

data Tuple : (a : Type) -> (b : Type) -> Type where
  MkTuple : a -> b -> Tuple a b

fst : {a : Type} -> {b : Type} -> Tuple a b -> a
fst = \t -> case t of
  MkTuple x y -> x

snd : {a : Type} -> {b : Type} -> Tuple a b -> b
snd = \t -> case t of
  MkTuple x y -> y

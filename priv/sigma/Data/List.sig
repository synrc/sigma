module Data.List where

data List : (a : Type) -> Type where
  Nil  : List a
  Cons : a -> List a -> List a

length : {a : Type} -> List a -> Nat
length = \xs -> case xs of
  Nil -> Z
  Cons y ys -> S (length ys)

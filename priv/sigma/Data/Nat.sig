module Data.Nat where

data Nat : Type where
  Z : Nat
  S : Nat -> Nat

plus : Nat -> Nat -> Nat
plus = \n m -> case n of
  Z   -> m
  S k -> S (plus k m)

multiply : Nat -> Nat -> Nat
multiply = \n m -> case n of
  Z   -> Z
  S k -> plus m (multiply k m)

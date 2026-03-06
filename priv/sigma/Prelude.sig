module Prelude where

data Unit : Type where
  MkUnit : Unit

data Bool : Type where
  False : Bool
  True : Bool

data Nat : Type where
  Z : Nat
  S : Nat -> Nat

foreign plus_int : Int -> Int -> Int
foreign minus_int : Int -> Int -> Int
foreign multiply_int : Int -> Int -> Int

plus : Nat -> Nat -> Nat
plus = \n -> \m -> case n of
  Z -> m
  S k -> S (plus k m)

multiply : Nat -> Nat -> Nat
multiply = \n -> \m -> case n of
  Z -> Z
  S k -> plus m (multiply k m)

not : Bool -> Bool
not = \b -> case b of
  False -> True
  True -> False

-- Note: 'case' and pattern matching in declarations are yet to be fully implemented in Parser/Typechecker.
-- For now we focus on the structure.

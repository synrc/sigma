module Data.Maybe where

data Maybe : (a : Type) -> Type where
  Nothing : Maybe a
  Just    : a -> Maybe a

maybe : {a : Type} -> {b : Type} -> b -> (a -> b) -> Maybe a -> b
maybe = \def -> \f -> \m -> case m of
  Nothing -> def
  Just x  -> f x

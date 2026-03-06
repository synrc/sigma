module Data.Ref where

foreign Ref : Type

foreign makeRef : {a : Type} -> a -> Ref

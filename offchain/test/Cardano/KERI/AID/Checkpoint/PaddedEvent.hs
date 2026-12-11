{- |
Module      : Cardano.KERI.AID.Checkpoint.PaddedEvent
Description : An honest event stretched through its anchor to a chosen size

The size bound is tested on events the binders read as honest: the empty anchor @[]@ at the end of an event is replaced by one string
of filler, and the version string is respelled to the new size. The result is not a signed event; it is the same event with room in
its anchor, so a refusal at the bound is the size guard and nothing else.
-}
module Cardano.KERI.AID.Checkpoint.PaddedEvent (
    padAnchor,
) where

import Cardano.KERI.AID.Checkpoint.Registration (hex6)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS

{- | The event stretched to exactly @size@ bytes. The event must end in an empty anchor and be at least two bytes shorter than
@size@.
-}
padAnchor :: Int -> ByteString -> ByteString
padAnchor size raw
    | BS.drop (n - 3) raw /= "[]}" = error "padAnchor: the event does not end in an empty anchor"
    | size < n + 2 = error "padAnchor: the size leaves no room for the filler"
    | otherwise =
        BS.take 16 head'
            <> hex6 size
            <> BS.drop 22 head'
            <> "[\""
            <> BS.replicate (size - n - 2) 120
            <> "\"]}"
  where
    n = BS.length raw
    head' = BS.take (n - 3) raw

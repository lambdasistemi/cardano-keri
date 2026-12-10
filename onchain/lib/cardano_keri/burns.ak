//// The shape of the burn branch of a minting policy that always permits burning.

use aiken/collection/list
use cardano/assets.{AssetName}

/// A non-empty mint map whose entries are all strictly negative. Empty cannot occur on-chain (a policy only runs when it
/// appears in the mint map); mapping it to the mint branch fails closed.
pub fn all_burns(entries: Pairs<AssetName, Int>) -> Bool {
  when entries is {
    [] -> False
    _ -> list.all(entries, fn(entry) { entry.2nd < 0 })
  }
}

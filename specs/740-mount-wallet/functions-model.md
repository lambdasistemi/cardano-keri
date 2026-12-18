# Functions (issue 740)

Only new or changed signatures. Reuse Singular 2.0.0's exports where they
exist (`runWalletTree :: String -> [(String, String)] -> [String] -> IO
ExitCode`, `walletIdentityLine :: String`, `sharedEnvironment`); add a ckeri
function only for what they do not cover.

- retiredNameRefusal :: environment -> arguments -> configuration ->
  Maybe refusal — the first retired name present, with its replacement.

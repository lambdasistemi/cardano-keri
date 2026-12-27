# The consumer page's browser check with its Playwright and Chromium, all from the nixpkgs revision the repository pins.
#   $(nix-build nix/consumer-browser.nix --no-out-link)/bin/consumer-browser-check <screenshot directory>
let
  pkgs = (builtins.getFlake "github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46").legacyPackages.${builtins.currentSystem};
  browsers = pkgs.playwright-driver.browsers.override { withFirefox = false; withWebkit = false; };
in
pkgs.writeShellApplication {
  name = "consumer-browser-check";
  runtimeInputs = [ pkgs.coreutils pkgs.nodejs ];
  text = ''
    export PLAYWRIGHT_MODULE=${pkgs.playwright-test}/lib/node_modules/playwright/index.mjs
    export PLAYWRIGHT_BROWSERS_PATH=${browsers}
    export PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD=1
    exec node simulator/consumer-browser-check.mjs "$@"
  '';
}

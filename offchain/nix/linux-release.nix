# nix/linux-release.nix — flake-owned Linux release artifact builders.
#
# Produces AppImage, DEB, and RPM from the ckeri runner. The AppImage is made
# by NixOS/bundlers; the DEB and the RPM by nixpkgs' fpm here.
# Release artifacts use the bare Cabal version; dev artifacts append -<shortRev>.
#
# The ckeriRunner already carries pkgs.cacert in runtimeInputs and exports
# SSL_CERT_FILE inside the wrapper, so the CA bundle is in the closure.
#
# The store-path name of the executable carries the version: the installed
# command is a link to it.
#
# The DEB and the RPM hold the runtime closure under /opt/ckeri and the link
# /usr/bin/ckeri, root's and writable by root alone. /nix is Nix's: the closure is
# relocated by replacing the store's path, in every file and link, with one of
# the same length, so that no offset or string table moves.
{ lib, pkgs, bundlers, exePackage, version, shortRev ? null }:

let
  # For dev artifacts, embed <version>-<shortRev> so the output file and the
  # DEB/RPM package version carry the dev suffix.
  packageVersion =
    if shortRev != null then "${version}-${shortRev}" else version;

  # Set the derivation `name` so the store-path name embeds the version; also
  # ensure meta.mainProgram is set (the AppImage bundler requires it).
  target = exePackage.overrideAttrs (old: {
    name = "ckeri-${packageVersion}";
    meta = (old.meta or { }) // {
      mainProgram = old.meta.mainProgram or "ckeri";
    };
  });

  closure = pkgs.closureInfo { rootPaths = [ target ]; };

  root = "/opt/ckeri";

  # Where an earlier package, whose files are under the store's path, is on a
  # machine with Nix: how one format lists its files and drops its record.
  preinstall = { list, dropRecord }:
    pkgs.writeText "ckeri-preinstall"
    (builtins.replaceStrings [ "@list@" "@drop_record@" ] [ list dropRecord ]
      (builtins.readFile ./linux-package-preinstall.sh));

  package = format: scripts:
    assert lib.assertMsg
      (builtins.stringLength builtins.storeDir == builtins.stringLength root)
      "relocation needs ${root} to be as long as ${builtins.storeDir}";
    pkgs.runCommand "${format}-single-ckeri" {
      nativeBuildInputs =
        [ pkgs.fpm pkgs.rpm pkgs.binutils pkgs.perl pkgs.gzip pkgs.shellcheck ];
    } ''
      set -euo pipefail
      export HOME="$TMPDIR" LC_ALL=C
      mkdir -p root${root} root/usr/bin scripts "$out"
      # links stay links; hard links are not kept, dpkg refusing an archive
      # whose hard links point into a package path it has not unpacked yet
      while IFS= read -r path; do
        cp -R -P --preserve=mode,timestamps "$path" root${root}/
      done < ${closure}/store-paths
      # the store is read-only; installed, root writes it and nobody else, and
      # what is executable stays so
      chmod -R u+w,go-w root

      { grep -rlFZ ${builtins.storeDir} root || true; } |
        xargs -0 -r perl -pi -e 's{${builtins.storeDir}}{${root}}g'
      find root -type l -lname '${builtins.storeDir}/*' -print0 |
        while IFS= read -r -d "" link; do
          to=$(readlink "$link")
          ln -sfn "${root}/''${to#${builtins.storeDir}/}" "$link"
        done
      # the manual pages name the store too, compressed
      find root -type f -name '*.gz' -print0 |
        while IFS= read -r -d "" file; do
          [ "$(gzip -dc "$file" | grep -caF ${builtins.storeDir})" != 0 ] || continue
          gzip -dc "$file" | perl -pe 's{${builtins.storeDir}}{${root}}g' | gzip -n -9 >rewritten
          cat rewritten >"$file"
        done
      ln -s ${root}/${builtins.baseNameOf "${target}"}/bin/ckeri root/usr/bin/ckeri
      left=$({ grep -rlF ${builtins.storeDir} root || true; } | head -n 5)
      [ -z "$left" ] || { echo "still names the store: $left" >&2; exit 1; }
      # the store gives every file the same time, and compiled Python files are
      # checked against it
      find root -exec touch -h -d @1 {} +

      ${scripts}
      shellcheck scripts/*
      ${lib.optionalString (format == "rpm") ''
        # rpm expands macros in its scripts
        sed -i 's/%/%%/g' scripts/*
      ''}
      fpm -s dir -t ${format} -n ckeri -v ${lib.escapeShellArg packageVersion} \
        -C root -p "$out/" "''${options[@]}" opt usr
    '';
in {
  appimage = bundlers.toAppImage target;
  # dpkg removes a folder a package lists once it is empty and no other package
  # lists it. A system may have /opt without any package owning it, so /opt is
  # held non-empty while ckeri is removed.
  deb = package "deb" ''
    install -m 644 ${
      preinstall {
        list = "dpkg -L ckeri";
        dropRecord =
          "sudo rm -f /bin/ckeri && sudo sh -c ': > /var/lib/dpkg/info/ckeri.list' && sudo dpkg --remove ckeri";
      }
    } scripts/preinstall
    install -m 644 ${./linux-deb-postinst.sh} scripts/postinst
    install -m 644 ${./linux-deb-prerm.sh} scripts/prerm
    install -m 644 ${./linux-deb-postrm.sh} scripts/postrm
    options=(--deb-no-default-config-files --before-install scripts/preinstall
      --after-install scripts/postinst --before-remove scripts/prerm
      --after-remove scripts/postrm)
  '';
  # the RPM owns every folder it brings below /opt, so that removing it takes
  # them away; the system's folders stay the system's
  rpm = package "rpm" ''
    install -m 644 ${
      preinstall {
        list = "rpm -ql ckeri";
        dropRecord = "sudo rm -f /bin/ckeri && sudo rpm -e --justdb ckeri";
      }
    } scripts/preinstall
    options=(--before-install scripts/preinstall
      --rpm-auto-add-directories
      --rpm-auto-add-exclude-directories /opt
      --rpm-auto-add-exclude-directories /usr
      --rpm-auto-add-exclude-directories /usr/bin
      --rpm-auto-add-exclude-directories /usr/share)
  '';
}

{
  description = "DarwinShims - native macOS stand-ins for the Linux desktop tools of a Nix setup";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

  outputs = {
    self,
    nixpkgs,
  }: let
    # macOS 27 needs Apple silicon
    system = "aarch64-darwin";
    pkgs = nixpkgs.legacyPackages.${system};
    inherit (pkgs) lib;

    # Only what the build reads: a change to docs or tests must not produce a
    # new app, because macOS ties the Accessibility grant to the exact binary.
    source = extra:
      lib.fileset.toSource {
        root = ./.;
        fileset = lib.fileset.unions ([./Package.swift ./Sources ./Resources ./scripts] ++ extra);
      };

    # Apart from the app: actool's output differs on every run, and the app's
    # signature covers it. So a change to the code does not touch the icons.
    senderIcons = pkgs.stdenvNoCC.mkDerivation {
      name = "darwin-shims-sender-icons";
      src = lib.fileset.toSource {
        root = ./.;
        fileset = lib.fileset.unions [./Resources/Senders ./scripts/sender-icons.sh];
      };
      buildPhase = ''
        export HOME="$TMPDIR/home"
        mkdir -p "$HOME"
        /bin/bash scripts/sender-icons.sh "$out"
      '';
      dontInstall = true;
      dontFixup = true;
    };

    package = pkgs.stdenvNoCC.mkDerivation {
      pname = "darwin-shims";
      version = "1.0.0";
      src = source [];

      # Uses Swift and the SDK from /Applications/Xcode.app, so the Nix sandbox
      # has to be off (the default on macOS).
      buildPhase = ''
        runHook preBuild
        export HOME="$TMPDIR/home"
        mkdir -p "$HOME"
        SENDER_ICONS=${senderIcons} SCRATCH_PATH="$TMPDIR/swift-build" /bin/bash scripts/bundle.sh "$out"
        # Keeps the garbage collector off them, or the next build would compile
        # them again, with another signature as the result
        ln -s ${senderIcons} "$out/share/darwin-shims/sender-icons"
        runHook postBuild
      '';
      dontInstall = true;
      # Fixup would strip the binaries and break their signatures
      dontFixup = true;

      meta = {
        description = "Native macOS stand-ins for the Linux desktop tools of a Nix setup";
        homepage = "https://github.com/m4r1vs/DarwinShims";
        # Of the code. The bundled Reforma fonts are CC BY-ND 4.0, which nixpkgs
        # would treat as unfree.
        license = lib.licenses.mit;
        mainProgram = "darwin-shims";
        platforms = [system];
      };
    };
  in {
    packages.${system}.default = package;

    checks.${system} = {
      build = package;
      unit-tests = pkgs.stdenvNoCC.mkDerivation {
        name = "darwin-shims-unit-tests";
        src = source [./Tests];
        buildPhase = ''
          export HOME="$TMPDIR/home"
          mkdir -p "$HOME"
          PATH="/usr/bin:/usr/sbin:/bin:/sbin:$PATH" /bin/sh scripts/swift.sh test \
            --disable-sandbox --scratch-path "$TMPDIR/swift-build"
          touch "$out"
        '';
        dontInstall = true;
        dontFixup = true;
      };
    };

    devShells.${system}.default = pkgs.mkShellNoCC {
      packages = with pkgs; [python3 swiftlint];
    };

    formatter.${system} = pkgs.alejandra;
  };
}

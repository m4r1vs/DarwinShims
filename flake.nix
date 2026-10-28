{
  description = "MenubarCompat - Native macOS Waybar-Compatible Menu Bar Daemon";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
  };

  outputs = {
    self,
    nixpkgs,
  }: let
    supportedSystems = ["x86_64-darwin" "aarch64-darwin"];
    forAllSystems = nixpkgs.lib.genAttrs supportedSystems;
    nixpkgsFor = forAllSystems (system: import nixpkgs {inherit system;});
  in {
    packages = forAllSystems (
      system: let
        pkgs = nixpkgsFor.${system};
      in {
        default = pkgs.stdenv.mkDerivation {
          pname = "menubar-compat";
          version = "0.1.0";
          src = ./.;

          buildPhase = ''
            export HOME="$(pwd)/.home"
            mkdir -p "$HOME" "$(pwd)/build"
            env -u LD -u CC -u CXX -u DEVELOPER_DIR -u SDKROOT -u NIX_LDFLAGS -u NIX_CFLAGS_COMPILE \
              PATH="/usr/bin:/usr/sbin:/bin:/sbin:$PATH" \
              /usr/bin/xcodebuild \
              -project MenubarCompat.xcodeproj \
              -scheme MenubarCompat \
              -configuration Release \
              CONFIGURATION_BUILD_DIR="$(pwd)/build" \
              -derivedDataPath "$(pwd)/.build" \
              CODE_SIGN_IDENTITY="" \
              CODE_SIGNING_REQUIRED=NO \
              CODE_SIGNING_ALLOWED=NO \
              OTHER_SWIFT_FLAGS="-disable-sandbox" \
              build

            env -u LD -u CC -u CXX -u DEVELOPER_DIR -u SDKROOT -u NIX_LDFLAGS -u NIX_CFLAGS_COMPILE \
              PATH="/usr/bin:/usr/sbin:/bin:/sbin:$PATH" \
              /usr/bin/xcrun swiftc -O -disable-sandbox CLI/main.swift -o "$(pwd)/build/menubar-compat"
          '';

          installPhase = ''
            mkdir -p "$out/Applications" "$out/bin"
            cp -r build/MenubarCompat.app "$out/Applications/"
            cp build/menubar-compat "$out/bin/menubar-compat"
            chmod +x "$out/bin/menubar-compat"
          '';

          meta = {
            description = "macOS-native Waybar-compatible status bar items";
            mainProgram = "menubar-compat";
            platforms = nixpkgs.lib.platforms.darwin;
          };
        };
      }
    );

    devShells = forAllSystems (
      system: let
        pkgs = nixpkgsFor.${system};
      in {
        default = pkgs.mkShell {
          buildInputs = with pkgs; [
            swiftlint
          ];
        };
      }
    );
  };
}

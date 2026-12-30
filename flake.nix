{
  description = "OCCT benchmark tool for Linux";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-parts.url = "github:hercules-ci/flake-parts";
    git-hooks = {
      url = "github:cachix/git-hooks.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    std = {
      url = "github:Daaboulex/nix-packaging-standard/release";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.git-hooks.follows = "git-hooks";
    };
  };

  outputs =
    inputs@{ flake-parts, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      systems = [ "x86_64-linux" ];

      imports = [ inputs.std.flakeModules.base ];

      flake.overlays.default = final: _prev: {
        occt = final.callPackage ./package.nix { };
        occt-testing = final.callPackage ./package.nix { branch = "Testing"; };
      };

      perSystem =
        { system, self', ... }:
        let
          # OCCT is a proprietary prebuilt binary (unfree).
          pkgs = import inputs.nixpkgs {
            inherit system;
            config.allowUnfree = true;
          };
        in
        {
          packages.occt = pkgs.callPackage ./package.nix { };
          packages.occt-testing = pkgs.callPackage ./package.nix { branch = "Testing"; };
          packages.default = self'.packages.occt;

          std.vm.window = {
            inherit pkgs;
            desktops = [ "sway" ];
            nodes.machine = {
              programs.nix-ld.enable = true;
              environment.systemPackages = [ self'.packages.occt ];
              virtualisation = {
                cores = 2;
                memorySize = 4096;
              };
            };
            testScript = ''
              with subtest("OCCT opens its window"):
                  desktop.start("occt")
                  desktop.wait_for_window("occt", timeout=300)
                  print(desktop.windows())
                  machine.screenshot("occt")

              with subtest("it has the loopback interface and no other"):
                  links = machine.succeed("nsenter --net=/proc/$(pgrep -x OCCTGUI)/ns/net ip -o link")
                  assert [link.split(": ")[1] for link in links.splitlines()] == ["lo"], links

              with subtest("what it opens and starts by name is there"):
                  missing = machine.succeed(
                      "pid=$(pgrep -x OCCTGUI); "
                      "eval \"$(tr '\\0' '\\n' < /proc/$pid/environ | grep -E '^(PATH|LD_LIBRARY_PATH)=' | sed 's/^/was_/')\"; "
                      "for command in aplay mpg123 xsel lspci; do "
                      "PATH=$was_PATH command -v $command >/dev/null || echo $command; done; "
                      "found=; for folder in ''${was_LD_LIBRARY_PATH//:/ }; do "
                      "[ ! -e $folder/libaio.so.1 ] || found=1; done; [ -n \"$found\" ] || echo libaio.so.1; "
                      "nsenter --mount=/proc/$pid/ns/mnt /bin/bash -c "
                      "'[ -s /usr/share/hwdata/pci.ids ] && /usr/bin/env true' || echo pci.ids"
                  )
                  assert missing == "", missing

              with subtest("it reaches the user's session bus"):
                  clients = desktop.run("busctl --user --no-pager --no-legend list")
                  assert "OCCTGUI" in clients, clients
            '';
          };

          checks.binary-pristine = inputs.std.lib.pristineBinaryCheck {
            inherit pkgs;
            package = self'.packages.occt;
            binaryPath = "opt/occt/occt-bin";
          };
          checks.binary-pristine-testing = inputs.std.lib.pristineBinaryCheck {
            inherit pkgs;
            package = self'.packages.occt-testing;
            binaryPath = "opt/occt/occt-bin";
          };
          checks.source-url-names-its-version = pkgs.runCommand "source-url-names-its-version" { } ''
            ${pkgs.lib.concatMapStringsSep "\n"
              (package: ''
                case ${pkgs.lib.escapeShellArg (builtins.head package.src.urls)} in
                */version:${package.version}) ;;
                *)
                  echo "${package.pname} ${package.version} is fetched from ${builtins.head package.src.urls}, which names no version, so the file behind the pinned hash changes when upstream releases"
                  exit 1
                  ;;
                esac
              '')
              [
                self'.packages.occt
                self'.packages.occt-testing
              ]
            }
            touch "$out"
          '';

          apps.occt = {
            type = "app";
            program = "${self'.packages.occt}/bin/occt";
            meta.description = "OCCT stability and stress-testing tool (stable branch)";
          };
          apps.occt-testing = {
            type = "app";
            program = "${self'.packages.occt-testing}/bin/occt";
            meta.description = "OCCT stability and stress-testing tool (testing branch)";
          };
          apps.default = self'.apps.occt;
        };
    };
}

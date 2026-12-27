{
  description = "Open-source Lua firmware and tools for LifeSmart LS034SL (ESP8266 + STM8S105)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs = { self, nixpkgs }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      py = pkgs.python3.withPackages (ps: [ ps.pyserial ]);
    in {
      devShells.${system}.default = pkgs.mkShell {
        packages = [
          pkgs.esptool
          pkgs.curl
          py
        ];
      };
    };
}

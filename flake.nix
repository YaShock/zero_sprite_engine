{
  description = "2D Game Engine in Odin with Raylib";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs = { self, nixpkgs, flake-utils }:
    flake-utils.lib.eachDefaultSystem (system:
      let
        pkgs = nixpkgs.legacyPackages.${system};
      in
      {
        devShells.default = pkgs.mkShell {
          buildInputs = with pkgs; [
            odin
            ols
            raylib

            # Additional dependencies that might be needed
            glfw
            libGL
            libX11
            libXrandr
            libXinerama
            libXcursor
            libXi

            # Audio backend for vendor:miniaudio (dlopen'd at runtime)
            alsa-lib

            # The Vulkan backend (ZSE_BACKEND=vulkan): the loader (dlopen'd by GLFW), shaderc
            # (GLSL to SPIR-V at runtime), and the validation layers (ZSE_VALIDATE=on)
            vulkan-loader
            shaderc
            vulkan-validation-layers
          ];

          VK_LAYER_PATH = "${pkgs.vulkan-validation-layers}/share/vulkan/explicit_layer.d";

          shellHook = ''
            echo "Odin + Raylib development environment loaded!"
            echo "Odin version: $(odin version)"
            echo ""
            echo "To run a demo:"
            echo "  odin run src/demos/breakout"
          '';

          LIBRARY_PATH = "${pkgs.lib.makeLibraryPath [
            pkgs.raylib
            pkgs.vulkan-loader
            pkgs.shaderc.lib
            pkgs.glfw
            pkgs.libGL
            pkgs.libX11
            pkgs.libXrandr
            pkgs.libXinerama
            pkgs.libXcursor
            pkgs.libXi
            pkgs.alsa-lib
          ]}";

          LD_LIBRARY_PATH = "${pkgs.lib.makeLibraryPath [
            pkgs.raylib
            pkgs.vulkan-loader
            pkgs.shaderc.lib
            pkgs.glfw
            pkgs.libGL
            pkgs.libX11
            pkgs.libXrandr
            pkgs.libXinerama
            pkgs.libXcursor
            pkgs.libXi
            pkgs.alsa-lib
          ]}";
        };
      }
    );
}

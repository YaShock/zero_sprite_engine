{
  description = "Procedural game engine in Odin with Vulkan";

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

            # The window and input (GLFW, which loads the X11 or Wayland libraries at runtime)
            glfw
            libX11
            libXrandr
            libXinerama
            libXcursor
            libXi

            # Audio backend for vendor:miniaudio (dlopen'd at runtime)
            alsa-lib

            # Vulkan: the loader (dlopen'd by GLFW), shaderc
            # (GLSL to SPIR-V at runtime), and the validation layers (ZSE_VALIDATE=on)
            vulkan-loader
            shaderc
            vulkan-validation-layers

            # The 3D world's shaders (src/engine/world/shaders, Slang), compiled at startup by libslang
            # (src/engine/vk_slang.odin)
            shader-slang
          ];

          VK_LAYER_PATH = "${pkgs.vulkan-validation-layers}/share/vulkan/explicit_layer.d";

          shellHook = ''
            echo "Odin + Vulkan development environment loaded!"
            echo "Odin version: $(odin version)"
            echo ""
            echo "To run a demo:"
            echo "  odin run src/demos/breakout"
          '';

          LIBRARY_PATH = "${pkgs.lib.makeLibraryPath [
            pkgs.vulkan-loader
            pkgs.shaderc.lib
            pkgs.shader-slang
            pkgs.glfw
            pkgs.libX11
            pkgs.libXrandr
            pkgs.libXinerama
            pkgs.libXcursor
            pkgs.libXi
            pkgs.alsa-lib
          ]}";

          LD_LIBRARY_PATH = "${pkgs.lib.makeLibraryPath [
            pkgs.vulkan-loader
            pkgs.shaderc.lib
            pkgs.shader-slang
            pkgs.glfw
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

{
  description = "IPED (digital forensic tool) packaged for Nix";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs = { self, nixpkgs }:
    let
      system = "x86_64-linux";

      # GPU transcription for local Whisper (NVIDIA only; tested on an RTX 3050, see the README).
      # Needs the unfree CUDA libraries and compiles CTranslate2 with CUDA locally,
      # which makes the build very slow. Off by default.
      withWhisperGpu = false;

      withFaceRecognition = true;

      pkgs = import nixpkgs {
        inherit system;
        config = nixpkgs.lib.optionalAttrs withWhisperGpu {
          allowUnfree = true;
          # Only build CUDA code for Ampere cards such as the RTX 3050 (compute
          # capability 8.6). This shortens the build, but the result will not run
          # on GPUs of other generations: remove this line (slower build) or list
          # more capabilities if your machines differ.
          cudaCapabilities = [ "8.6" ];
        };
      };

      lib = pkgs.lib;

      # Plain JDK 11: builds Sleuthkit's Java bindings and runs IPED's
      # command-line processing (no JavaFX needed there).
      jdk = pkgs.jdk11;

      # Liberica "Full" JDK 11 (bundles JavaFX): used only by the analysis GUI.
      jdkFx = pkgs.callPackage ./liberica-jdk-full.nix { };

      # Optional external tools (OCR, libyal parsers, RegRipper's perl, ...).
      # See tools.nix; anything missing from nixpkgs is skipped with a warning.
      # withWhisper = true adds faster-whisper to the Python environment (local
      # Whisper audio transcription, CPU only; see the README). It pulls in large
      # machine-learning dependencies and makes builds much slower; set it to
      # false if you do not need Whisper.
      tools = import ./tools.nix { 
        inherit pkgs jdk libyalPkgs; 
        withJep = true; 
        withWhisper = false; 
        inherit withWhisperGpu withFaceRecognition; 
      };

      # The libyal libraries and tools, built from pinned git tags (libyal/ directory).
      libyalPkgs = pkgs.callPackage ./libyal { };

      # Sleuthkit gets extra disk-image formats from libyal's libbfio, libvmdk, libvhdi
      # and libvslvm (VMDK, VHD, LVM) and from nixpkgs' afflib (AFF).
      sleuthkit-iped = pkgs.callPackage ./sleuthkit-iped.nix {
        inherit jdk;
        inherit (libyalPkgs) libbfio libvmdk libvhdi libvslvm;
      };

      iped = pkgs.callPackage ./iped.nix {
        inherit jdk sleuthkit-iped;
        toolsBin = tools.bin;
        toolsLib = tools.lib;
      };

      # Libraries the Liberica JDK dlopen()s at runtime. They are not declared
      # dependencies of its .so files, so autoPatchelf can't wire them up.
      guiLibs = with pkgs; [
        fontconfig freetype gtk3 glib pango cairo gdk-pixbuf atk
        libGL alsa-lib
        libx11 libxext libxi libxrender libxtst
      ];

      iped-search = pkgs.writeShellScriptBin "iped-search" ''
        set -eu
        cd "''${1:?usage: iped-search <case-output-folder>}"
        export PATH=${jdkFx}/bin:${lib.makeBinPath tools.bin}:$PATH
        # MPlayer creates its configuration directory on its first run; IPED's MPlayer
        # test fails until then (seen with a fresh home directory).
        if [ ! -e "$HOME/.mplayer" ] && [ ! -e "''${XDG_CONFIG_HOME:-$HOME/.config}/mplayer" ]; then
          mplayer </dev/null >/dev/null 2>&1 || true
        fi
        export LD_LIBRARY_PATH=${lib.makeLibraryPath (guiLibs ++ tools.lib)}''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}
        exec java -jar iped/lib/iped-search-app.jar
      '';
    in {
      packages.${system} = {
        inherit sleuthkit-iped iped iped-search;

        # `nix build .` / `nix profile install .` gives both commands.
        default = pkgs.symlinkJoin {
          name = "iped-with-search";
          paths = [ iped iped-search ];
        };
      };
    };
}

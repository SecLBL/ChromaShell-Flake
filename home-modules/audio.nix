inputs:

{ config, lib, pkgs, ... }:

let
  inherit (lib) mkIf;
  cfg = config.programs.chromashell;

  # Upstream (0.5.6) adds 10 ms latency per underrun and "reduces" it by
  # 1 sample per ~10 s, so it never drains. Patched: every ~100 underrun-free
  # cycles, buffered audio that was never needed (min queue fill minus 20 ms
  # margin) is dropped at once.
  # ponytail: recheck on deepfilternet bumps, drop when upstream fixes it.
  deepfilternet = pkgs.deepfilternet.overrideAttrs (o: {
    patches = (o.patches or [ ]) ++ [ ../patches/deepfilter-ladspa-drain-latency.patch ];
  });

  audioPath = lib.makeBinPath [
    pkgs.pipewire
    pkgs.jq
    pkgs.coreutils
    pkgs.gnugrep
    pkgs.gawk
    pkgs.bash
  ];
in
{
  config = mkIf (cfg.enable && cfg.audio.enable) {

    # LV2 symlinks kept for manual debugging with jalv/lv2ls; the chains
    # themselves resolve plugins via LV2_PATH/LADSPA_PATH below.
    home.file = {
      ".lv2/lsp-plugins.lv2".source = "${pkgs.lsp-plugins}/lib/lv2/lsp-plugins.lv2";
      ".lv2/fil4.lv2".source        = "${pkgs.x42-plugins}/lib/lv2/fil4.lv2";
    };

    # Audio chains — own PipeWire client instance hosting the filter-chain
    # graphs (chains.conf). Starts with WirePlumber, restarts on crash.
    systemd.user.services.chromashell-audio = {
      Unit = {
        Description = "ChromaShell audio chains (PipeWire filter-chains)";
        After    = [ "wireplumber.service" "pipewire.service" ];
        PartOf   = [ "wireplumber.service" ];
        Requires = [ "wireplumber.service" "pipewire.service" ];
      };
      Service = {
        Type        = "simple";
        ExecStart   = "${config.xdg.configHome}/chromashell/audio/start-audio.sh";
        Restart     = "on-failure";
        # DeepFilterNet's worker thread is plain SCHED_OTHER (only the data
        # loops get RT). Under full CPU load from app.slice it starves, each
        # underrun adds 10 ms of latency. session.slice (like pipewire) gets
        # its own CPU share next to app.slice.
        Slice       = "session.slice";
        RestartSec  = "3s";
        Environment = [
          "PATH=${audioPath}"
          "LADSPA_PATH=${deepfilternet}/lib/ladspa"
          "LV2_PATH=${pkgs.lsp-plugins}/lib/lv2:${pkgs.x42-plugins}/lib/lv2"
        ];
        StandardOutput = "journal";
        StandardError  = "journal";
      };
      Install.WantedBy = [ "wireplumber.service" ];
    };

  };
}

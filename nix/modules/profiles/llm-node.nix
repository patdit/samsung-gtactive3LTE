# LLM-Knoten fuer das Galaxy Tab Active3 LTE (SM-T575): kein Desktop, nur
# Netzwerk, SSH und llama-server.
#
# Wird in flake.nix als nixosConfigurations.sm-t575-llm zusaetzlich zum
# Geraetemodul geladen.
#
# Alle Tablets bekommen dasselbe Image. Vor dem ersten Start auf die Karte
# kopieren (nie in Git ablegen):
#   /var/lib/llm/authorized_keys                       oeffentlicher SSH-Schluessel
#   /var/lib/models/model.gguf                         das Modell
#   /var/lib/firmware/brcm/...                         Samsungs WLAN-Firmware
#   /etc/NetworkManager/system-connections/*.nmconnection   WLAN, Rechte 0600
#
# llama-server hat hier keine Anmeldung: nur in einem eigenen, vom Internet
# aus nicht erreichbaren Netz betreiben.
{ config, lib, pkgs, ... }:

{
  # Eigener Starteintrag und eigenes Dateisystem-Label, damit andere
  # Installationen auf dem Tablet unberuehrt bleiben. ext4 erlaubt 16 Zeichen.
  duranium.boot = {
    rootLabel = "nixos-t575-llm";
    entryName = "duranium-nixos-llm";
    entryTitle = "Duranium NixOS LLM-Knoten (SM-T575)";
  };

  # Der SSH-Schluessel liegt nur auf der Karte, nicht im oeffentlichen Repo.
  # Ohne diese Datei ist kein Login moeglich (Passwort-Login ist aus). Die
  # Datei muss root gehoeren und darf nur fuer root schreibbar sein.
  services.openssh.authorizedKeysFiles = [ "/var/lib/llm/authorized_keys" ];
  # Der Benutzer hat kein Passwort; ohne das hier waere sudo unmoeglich.
  security.sudo.wheelNeedsPassword = lib.mkForce false;

  # Das Dateisystem beim ersten Start auf die ganze Partition vergroessern.
  fileSystems."/".autoResize = true;

  # Eindeutiger Name pro Tablet trotz gleichem Image: llm-<6 Zeichen>.
  networking.hostName = lib.mkForce "";
  networking.networkmanager.settings.main.hostname-mode = "none";
  systemd.services.llm-hostname = {
    description = "Set a unique host name from the machine id";
    wantedBy = [ "multi-user.target" ];
    before = [ "NetworkManager.service" "avahi-daemon.service" ];
    path = [ pkgs.coreutils ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      id=$(cut -c1-6 /etc/machine-id)
      echo "llm-$id" > /proc/sys/kernel/hostname
    '';
  };

  # Im Netz als llm-xxxxxx.local auffindbar.
  services.avahi = {
    enable = true;
    openFirewall = true;
    publish = {
      enable = true;
      addresses = true;
    };
  };

  services.llama-cpp = {
    enable = true;
    openFirewall = true;
    settings = {
      host = "0.0.0.0";
      port = 8080;
      model = "/var/lib/models/model.gguf";
      ctx-size = 4096;
      parallel = 1;
      # Schnellste Einstellung im Tempotest auf einem SM-T575 (9,8 Tokens/s).
      threads = 4;
      no-repack = true;
    };
  };
  systemd.services.llama-cpp = {
    unitConfig.ConditionPathExists = "/var/lib/models/model.gguf";
    serviceConfig.RestartSec = lib.mkForce 10;
  };
  systemd.tmpfiles.rules = [
    "d /var/lib/llm 0755 root root -"
    "d /var/lib/models 0755 root root -"
  ];

  # Stromsparen beim WLAN aus: der Knoten haengt am Netzteil.
  networking.networkmanager.wifi.powersave = false;

  # Die WLAN-Firmware haengt sich manchmal auf, und ein Neuladen des Treibers
  # hilft laut Projekt nicht. Darum neu starten, wenn der Router dreimal in
  # Folge nicht antwortet. War seit dem Start noch nie Verbindung da, passiert
  # nichts: so entsteht keine Neustart-Schleife bei falschem WLAN-Passwort
  # oder ausgeschaltetem Router.
  systemd.services.llm-wifi-watchdog = {
    description = "Reboot when the network was up and is gone";
    path = [ pkgs.coreutils pkgs.gawk pkgs.iproute2 pkgs.iputils pkgs.systemd ];
    serviceConfig.Type = "oneshot";
    script = ''
      state=/run/llm-wifi-watchdog
      gateway=$(ip -4 route show default | awk '{print $3; exit}')
      if [ -n "$gateway" ] && ping -c 3 -W 3 "$gateway" > /dev/null 2>&1; then
        echo 0 > "$state"
        exit 0
      fi
      [ -e "$state" ] || exit 0
      failures=$(( $(cat "$state") + 1 ))
      echo "$failures" > "$state"
      echo "gateway not reachable ($failures/3)"
      if [ "$failures" -ge 3 ]; then
        systemctl reboot
      fi
    '';
  };
  systemd.timers.llm-wifi-watchdog = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "3min";
      OnUnitActiveSec = "2min";
    };
  };

  # Bildschirm nach einer Minute aus: weniger Waerme und Strom.
  boot.kernelParams = [ "consoleblank=60" ];
}

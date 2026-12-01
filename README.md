# ThermalWatch

Menu-bar app whose icon turns red while macOS throttles the CPU because of heat. Clicking the icon shows thermal pressure, die temperature, CPU frequency, power and per-core load for the last 10 minutes. The **Activity Monitor** button at the bottom of the panel opens Activity Monitor, to see which processes are using the CPU.

## Build / install

```sh
./build.sh            # builds build/ThermalWatch.app
./build.sh --install  # also copies it to /Applications and launches it
```

Launch at Login (checkbox at the bottom of the panel, off by default) adds the app to System Settings › General › Login Items; turn it on from the copy in /Applications. From the command line: `/Applications/ThermalWatch.app/Contents/MacOS/ThermalWatch --launch-at-login on|off`.

## Throttling

The icon follows the system thermal pressure level, the value `powermetrics --samplers thermal` prints: red at Moderate, Heavy, Trapping or Sleeping, the normal menu-bar thermometer at Nominal. It is read from the same notification powermetrics reads (`com.apple.system.thermalpressurelevel`), so it needs no root and changes as soon as the level does.

## Graphs

Die temperature is the maximum and mean of the SoC die sensors (`PMU tdie*`, `PMU2 tdie*`), read every 2 s through the private IOHIDEventSystemClient API. It needs no root. Apple doesn't document which core or cluster each sensor sits on.

CPU frequency, power and core load come from powermetrics, which the app runs while it is open:

```sh
sudo -n /usr/bin/powermetrics --samplers cpu_power -i 2000 -f plist -b 1
```

powermetrics needs root. Until sudo can run it without a password, the panel shows an **Allow…** button. It asks for an administrator password once and adds `/etc/sudoers.d/thermal-watch`, which allows only that exact command:

```
<user> ALL = (root) NOPASSWD: /usr/bin/powermetrics --samplers cpu_power -i 2000 -f plist -b 1
```

To remove it: `sudo rm /etc/sudoers.d/thermal-watch`.

The thermal pressure strip and the shading behind the frequency and power charts show each throttled stretch by level: yellow for Moderate, orange for Heavy, red for Trapping and Sleeping. Hovering any time chart shows every chart's values at that moment, and core load for that sample; hovering a core bar shows its frequency.

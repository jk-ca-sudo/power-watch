# Power Watch

Menu bar app for MacBooks (built and tested on a MacBook Pro M5 Max). Shows, once a second, the watts coming in from the
adapter, the watts the Mac is using, and the watts going into or out of the battery. Sounds an
alarm when the battery drains while plugged in.

<p>
  <img src="docs/now-light.png" width="390" alt="The Now tab in light mode: adapter input, system load, battery flow, adapter use and a live chart">
  <img src="docs/now-dark.png" width="390" alt="The same Now tab in dark mode">
</p>

An ordinary moment, in light mode and dark mode. Power Watch follows your Mac's appearance.

<p>
  <img src="docs/alarm-light.png" width="390" alt="The Now tab during a drain, light mode: battery out 25 W, adapter at 100 percent, two alerts showing">
  <img src="docs/alarm-dark.png" width="390" alt="The same drain in dark mode">
</p>

The adapter is overwhelmed and the battery is draining (shown here with the built-in drill). When that happens, this banner takes over the top of the screen and an alarm repeats until it clears or you silence it:

<img src="docs/banner.png" width="600" alt="Red banner: Draining while plugged in, with Silence and Snooze buttons">

## Why I built this

My new MacBook Pro M5 Max was chewing through its battery while it was plugged in.

I had several Claude sessions going at once, plus heavy Python test runs and builds. Together they pulled more power than the charger could deliver, so the battery quietly made up the difference.

macOS does not warn you when this happens, and the battery numbers it reports are 20 to 30 seconds old.

So I built Power Watch. It reads the Mac's power sensors once a second and shows three numbers: what the charger is giving, what the Mac is using, and what is going into or out of the battery. The moment the battery starts draining while plugged in, it tells you, loudly.

If you push your MacBook hard, I hope it helps you too. Grab the disk image from the [latest release](https://github.com/jk-ca-sudo/power-watch/releases/latest) and follow the "Read me first" note inside.

## More screens

Every setting is one tap away, in tabs across the top of the panel.

**Light**

<p>
  <img src="docs/alerts-light.png" width="262" align="top" alt="The Alerts tab in light mode: the Battery buffer card switched on, then a card per rule with its switch, trip point and delay">
  <img src="docs/sounds-light.png" width="262" align="top" alt="The Sounds tab in light mode: alarm sound, repeat time, banner, speech and volume options">
  <img src="docs/display-light.png" width="262" align="top" alt="The Display tab in light mode: text size, menu bar reading, refresh rate and adapter rating">
</p>

**Dark**

<p>
  <img src="docs/alerts-dark.png" width="262" align="top" alt="The Alerts tab in dark mode">
  <img src="docs/sounds-dark.png" width="262" align="top" alt="The Sounds tab in dark mode">
  <img src="docs/display-dark.png" width="262" align="top" alt="The Display tab in dark mode">
</p>

Alerts, Sounds and Display. Text comes in Compact, Normal and Comfortable sizes.

**Battery buffer** (new in 1.2.0, off by default): under heavy load a Mac on its adapter dips into the battery for short peaks. Turn the buffer on at the top of the Alerts tab and the two drain alerts stay quiet while the charge is above the level you pick (80% to start). At that level or lower they work as usual, and the panel and menu bar still show the drain.

## For developers

- Build and test: `./build.sh` (runs the self-test). Install and start: `./build.sh --install`.
- Package for sharing: `./package.sh` makes `dist/PowerWatch-<version>.dmg` (universal, ad-hoc signed, not notarized; see `INSTALL.txt`).
- Installed copy: `/Applications/Power Watch.app`. Settings live in the `local.powerwatch` defaults.
- Event log: `~/Library/Logs/PowerWatch/events.log`.

## Where the numbers come from

The System Management Controller, read directly (no admin rights): `PDTR` adapter input,
`B0AP` battery power, system load worked out as input minus battery flow (the `PSTR` reading runs a second late; desktops and Intel Macs still use it), `VD0R`/`ID0R` input volts and amps, `BUIC` charge,
`B0AT` battery temperature. The usual AppleSmartBattery values refresh only every 20 to 30
seconds, which is why other tools lag.

macOS reports only the wattage of the power contract in force. A 140 W charger steps down to
94 W (20 V) when the Mac needs little. Power Watch remembers the highest wattage each charger
has shown; a rating can also be entered in Settings or with `--set-adapter-rating 140`.

## Command line (binary inside the app)

`--sample N` print N readings · `--probe` raw sensor values · `--selftest` · `--drill` start with
a 25 s simulated drain · `--silent` no sound · `--open` open the panel · `--login-item on|off` ·
`--render DIR` draw the dashboard and banner to PNG files.

## License

MIT. See `LICENSE`.

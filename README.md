# Projector Control

Projector Control is a desktop application for monitoring and controlling Panasonic
and Christie projectors. Projector Control Team publishes the regular and Beta
channels for Windows x64 and macOS Apple Silicon.

## Installation and support

[Release downloads](https://github.com/staspopov/projector-grid-releases/releases)
may also contain older Projector Grid installers. Choose only packages named
Projector Control for your platform and channel. If none are listed, see the
[build instructions](DEVELOPMENT.md). Report problems in
[Issues](https://github.com/staspopov/projector-grid/issues).

Both channels install independently with empty profiles. They do not upgrade
Projector Grid or import its settings, recent files or startup project. Open a
copy of an existing .pgrid file explicitly. The format remains v3 and saving
to the original path changes the same file for every installation.

## Main features

- **Multi-projector workspace** - an infinite canvas where projectors are represented as draggable cards. Arrange them to match your physical setup, select multiple at once, and send commands to the whole rig in a click.

- **Real-time monitoring** - a live table view showing power state, shutter, input, temperatures, runtime, voltage, and errors for every projector at a glance.

- **Group control** - organize projectors into named groups and target commands at a group or all projectors simultaneously.

- **Full control panel** - power, shutter, OSD, input selection, lens shift, focus, zoom, test patterns, picture modes, and other system settings - all in one panel.

- **Brightness and color** - adjust light output with operating mode profiles (Normal/Eco/Quiet/User), fine-tune color matching (3-color, 7-color), and dial in color temperature with white balance controls.

- **Geometry correction** - correct image distortion with keystone, curved, and corner correction modes. Corner mode offers an interactive canvas with draggable handles and arrow-key fine-tuning. Includes linearity and pincushion.

- **OSC integration** - receive commands from show control systems over UDP and broadcast live projector status back. Works with any OSC-capable tool (Qlab, TouchDesigner, Resolume, etc.).

- **Persistent projects** - save and reopen workspace layouts, with undo/redo, dirty tracking, and a recent projects list.

- **Auto-discovery** - scan your local subnet to find projectors automatically without entering IPs manually.

## System requirements

- **Windows**: Windows 10 (64-bit) or later
- **macOS**: macOS 12 (Monterey) or later - Apple Silicon (ARM64)
- A local network connection to your projectors (NTCONTROL/TCP); OSC integration additionally requires UDP access on your configured port

## Contributing

All contributions are welcome - bug reports, feature requests, or code.

If you'd like to contribute code, please open an issue to discuss before submitting a pull request.

Information about the project setup can be found in the [development documentation](./DEVELOPMENT.md)

## License and modifications

Based on [Projector Grid](https://github.com/zap-syr/projector-grid) by Aleksei
Vlasov, © 2025-2026. Modified on 2026-12-17 for independent installation,
branding and separate profiles. Distributed under the [GNU GPL v3](LICENSE.md)
without warranty. See **About → View Licenses** for the license text, attribution
and third-party notices.

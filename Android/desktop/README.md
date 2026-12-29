# Meterkat desktop prototype

The Desktop prototype workflow builds release app images for Windows and Linux x64. Download and extract the archive for your OS, then launch `Meterkat.exe` on Windows or `bin/Meterkat` on Linux. Each archive carries the JVM, Python, and companion. The window shows the first provider from Android's sample data.

On launch, the bundled Python reuses the companion already listening on the configured port. On Linux it starts the existing curl install's user service if its unit exists and it is stopped. Otherwise the bundled companion opens the same per-user configuration and serves in its own process. Closing the window ends the JVM. The companion is expected to stay up for the rest of the login session.

The prototype leaves the tray empty and reports zero tray memory. A future tray icon should run independently of the Compose window. Keeping it in a platform-native helper lets the window JVM exit and keeps tray memory independently measurable.

The workflow reports RSS and private memory in MB for each process after 60 seconds idle, at five-minute intervals during automated chart scrubbing (five minutes on Windows and 30 minutes on Linux), and at 60 seconds and five minutes after closing the window. These are hosted runner measurements using software rendering, a 96 MiB maximum Java heap, and a companion with provider polling disabled. Windows reports private committed memory and Linux reports private resident memory. The workflow also reopens the window to check that the companion survives and is reused.

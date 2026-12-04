# Simpfony

A small Mac menu bar app that turns two Apple Studio Displays into one stereo pair:
the **left** channel plays on one display and the **right** channel on the other.

Every speaker in a display plays its side. Display A plays the left channel through
all of its speakers, and display B plays the right.

## Requirements

- macOS 14.2 (Sonoma) or later
- Xcode Command Line Tools: `xcode-select --install`

## Build and install

```bash
./build.sh
cp -R build/Simpfony.app /Applications/
open /Applications/Simpfony.app
```

A speaker icon appears in the menu bar. The first time you turn stereo on, macOS asks
for permission to record **System Audio**. Allow it. Without it, you'll hear silence.
To change it later: System Settings → Privacy & Security → Screen & System Audio Recording.

## Using it

1. Click the menu bar icon. Simpfony picks your two Studio Displays automatically.
2. Turn on the switch.
3. Click **Test left → right**. A tone plays on the left speaker, then on the right.
   If the tone plays on the wrong sides, click **Swap left/right**.

Keep your Mac's sound output set to either Studio Display as usual. Simpfony mutes
that normal output while it runs and plays the stereo version instead. When you turn
it off or quit, sound goes back to normal.

- **Volume keys** still work. With "Keep both displays at the same volume" turned on,
  a change on one display is copied to the other.
- **Slider**: an extra level control inside Simpfony.
- **Open at login**: works best when the app is in /Applications.

## How it works

- A Core Audio *process tap* captures everything the Mac plays, except Simpfony itself.
  The tap mutes the original output while it runs.
- Simpfony builds a private *aggregate device* from both displays and the tap. The
  left display is the clock source, and drift correction keeps the right display in time.
- A real-time callback sends the left channel to every output channel of the left
  display, and the right channel to every output channel of the right display.
- The displays' microphones are switched off for that callback, so the mic is not used.

## Notes

- The app is signed ad hoc. After you rebuild, macOS may ask for audio permission again.
- Spatial Audio and Dolby Atmos are mixed down to stereo before Simpfony plays them.

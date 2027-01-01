# Audio credits

The **Crowd** sound style includes 36 offline reactions. The applause, cheers, whistles and laughter are original Scoretrackrr effects. The project makes these original effects and their variations available under the [MIT license](LICENSE).

The first miss reaction, [the Wilhelm scream](https://commons.wikimedia.org/wiki/File:Wilhelm_Scream.ogg), comes from the Sunset Editorial sound library. It is available under [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/). The app includes a trimmed mono PCM excerpt in `static/audio/sitcom/miss.wav`.

**Classic** and **Arcade** use original Scoretrackrr effects. **Fun** plays the **Crowd** recordings described above. The release includes no film or television dialogue.

## Make a personal pack

1. Open **Settings → Audio → Sound packs by game**. Choose X01, Cricket, Darts practice or another game. Each game remembers one choice on this device.
2. Select an event, then **Create with audio files**. Choose one to three different clips. The app activates the new pack for that game. Choose **Replace event sounds** to change one event in a personal pack. Select all the clips you want to keep for that event.
3. Preview the event. When several clips are available, the app shuffles them, plays each once and avoids repeating the last clip at the start of a new cycle.
4. Choose **Default** to stop using a pack for that game. Editing a shared pack affects every game using it. Deleting a pack restores the default for those games.

A partial pack uses the default sound style for missing events. Darts uses up to 12 events. Other games opt in when you assign a pack and use `single` for a score, `turn` when the active player changes and `win` on completion.

### Import a ZIP

Create a UTF-8 file named `manifest.json` at the root of your ZIP. This example replaces a miss and a win.

```json
{
  "version": 1,
  "name": "Friday night",
  "events": {
    "miss": ["miss.wav", "miss-2.mp3"],
    "win": ["sounds/cheers.ogg"]
  }
}
```

Include the named files at the exact paths shown, then choose **Import a ZIP pack**. Use relative paths with forward slashes. Files must be inside the archive. Keep a separate copy of the ZIP for your other devices.

| Event key | Played for |
| --- | --- |
| `single` | Single hit |
| `double` | Double hit |
| `triple` | Triple hit |
| `bull` | Outer bull |
| `doubleBull` | Inner bull |
| `high` | High score |
| `maximum` | Maximum score |
| `miss` | Miss |
| `bust` | Bust |
| `turn` | Player change |
| `legWin` | Leg won |
| `win` | Match won |

Use one to three MP3, WAV or OGG clips per event, up to 10 seconds and 3 MiB each. Use mono or stereo at up to 96 kHz. Codec availability depends on the device. For the widest compatibility, use PCM WAV. Use a standard ZIP without encryption or archive comments, with stored or deflated entries, up to 24 MiB compressed and expanded, 100 entries and a 32 KiB manifest.

The app reads only the files you select. It has no online sound catalog. Personal packs stay out of iCloud Drive and Google Drive sync. Only import audio you have permission to use.

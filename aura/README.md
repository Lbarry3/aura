# Aura for Windows

Aura is a portable Windows Spotify companion. The end user only needs:

- Windows 10/11
- Spotify Desktop
- Aura.exe

No Qt, CMake, Visual Studio, Python, PulseAudio, `parec`, or developer setup is required.

## Use
1. Install Spotify Desktop and sign in.
2. Extract the Aura ZIP.
3. Run `Aura.exe`.
4. Play a song in Spotify.

Aura uses Windows' Global System Media Transport Controls to read Spotify's current track and control playback. Synced lyrics come from LRCLIB.

The packaged release should be built with Qt 6.8+ and deployed with `windeployqt`; all Qt DLLs/plugins/QML modules are included beside Aura.exe.

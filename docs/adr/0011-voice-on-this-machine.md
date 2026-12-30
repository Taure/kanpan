# 11. Voice, turned into text on this machine

Date: 2026-12-30

## Status

Accepted.

## Context

The operator wants to talk to the deck, on the phone as at the desk:
answer a thread, set a goal, without typing. Speech to text services exist
in the EU (Mistral, Berget, Klang), but each sends the operator's voice to
a third party and needs an API key. KBLab, the National Library of Sweden's
lab, publishes KB-Whisper, Whisper trained further on Swedish, in the
format whisper.cpp runs; its small model runs on a laptop's CPU in a few
seconds per recording.

## Decision

- **On this machine.** The deck runs `whisper-cli` (whisper.cpp) with a
  local model. The operator chose KB-Whisper small. No audio leaves the
  machine kanpan runs on.
- **Text into the box, never sent.** A Speak button by the text boxes of
  the Talk tab records in the browser; the text comes back into the box
  for the operator to read and change. Nothing is sent or decided by voice.
- **A fixed format.** The browser sends 16 kHz mono 16-bit PCM WAV, as
  base64 in JSON, at most two minutes. kanpan checks the header before
  anything runs; any other file is refused.
- **Operator only.** `GET /api/voice` says whether voice is set up and
  `POST /api/voice` turns a recording into text, both for the operator and
  devices. No agent token reaches them.
- **One at a time, bounded.** One recording runs at a time; another is
  refused with 503. whisper gets 50 seconds and 64 KB of output, then is
  killed. It runs by full path without a shell, with fixed arguments.
- **Nothing kept.** The recording is written 0600 under kanpan's directory
  for whisper to read and deleted when it is done; one left by a crash is
  deleted when kanpan starts, and whisper is killed when kanpan stops.
  Neither the audio nor the
  text reaches the journal or the log.
- **Set up by a file.** `voice.json` in kanpan's directory names `cli`,
  `model` and optionally `language` (`auto` or two letters). Without it the
  button does not show.
- **The microphone is the page's only.** The deck sends a
  `Permissions-Policy` that allows the microphone to its own origin and
  turns off camera, location, payment and USB.

## Consequences

Swedish is transcribed better than with Whisper itself; English somewhat
worse. A larger KB-Whisper model, or another whisper.cpp model, is a change
to `voice.json`.

A recording ties up a few CPU cores for some seconds. Two minutes of audio
is about 5 MB of request; that route alone takes bodies that large.

The browser decodes and resamples the recording itself (Web Audio), so the
deck needs no audio library and no `ffmpeg`.

# Chess Mortem

Chess Mortem reviews your chess games and explains every move in plain English.
It's a free chess analyzer that runs on your phone.

[![Play the Chess Mortem video on YouTube](.github/video.jpg)](https://www.youtube.com/watch?v=zEQpWeblFD8)

▶ [Watch the video on YouTube](https://www.youtube.com/watch?v=zEQpWeblFD8)

## Game review

- Every move is rated from Brilliant to Blunder and explained in one line, such
  as the fork you allowed or the piece you left hanging.
- Tap Show to watch a fork or a mate play out on the board.
- On every mistake or blunder, see the move you should have played and why.
- Try any move in any position and see whether it would have worked.
- Jump straight to the moves that decided the game.
- See the accuracy for both players, overall and by phase, with a graph of who
  was winning.
- See the name of the opening and where the game left the book.

## Getting your games in

- Add your online username and the app finds your recent games on popular chess
  sites.
- Share a game from your chess app, or paste a PGN.
- Open or share a picture of a chessboard and analyze the position, or set one
  position up by hand.

## Puzzles

- Solve puzzles built exclusively from your own games, at the moves where you or
  your opponent went wrong.
- Train on 100,000 rated puzzles by theme, such as forks, pins, mates or
  endgames. They follow your rating as it changes.

## Engine, sharing and looks

- Stockfish 16 is included, and Stockfish 18 is an optional download. Set the
  depth from 10 to 22.
- Ask an AI for more on any move, using a free key from Groq, Google Gemini,
  OpenRouter or NVIDIA NIM. This is optional, and no card is needed.
- Share a game as a GIF, or as a PGN with every move's rating and evaluation.
- Choose your board theme and piece set.

## Building

```bash
flutter pub get
flutter run --release
```

A release build has no Logs screen. To include it,

```bash
flutter run --release --dart-define=SHOW_LOGS=true
```

Debug builds (`flutter run`) always have it.

## Privacy

The app is open source (GPL), with no ads, sign-up or daily limit. Analysis and
puzzles work offline, and your games stay on your phone. Only two things are
ever sent, each only when you use that feature:

- Your username, to the site you play on, to find your games.
- The position, the moves around it and the engine's assessment, to your AI
  provider, when you ask for an explanation.

The app collects nothing. See [PRIVACY.md](PRIVACY.md).

## License

Copyright © 2026 Apurba Saha

Chess Mortem is free software under the GNU General Public License, version 3
or later (see [LICENSE](LICENSE)). It is built on the
[Stockfish](https://github.com/official-stockfish/Stockfish) engine, also GPL-3.0.

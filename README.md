# On a String · 留两杆

English | [简体中文](README.zh-CN.md)

**Film a bucket of balls. Get your shots already cut.**

An iPhone app for practicing golf on your own. Prop up the phone and hit. It finds each swing, cuts it from takeaway to finish, and lets you compare your misses with your own good shots.

| All practices | One practice | Motion | Compare |
|:---:|:---:|:---:|:---:|
| <img src="docs/screenshots/en-list.png" width="200" alt="All practices"> | <img src="docs/screenshots/en-practice.png" width="200" alt="One practice"> | <img src="docs/screenshots/en-motion.png" width="200" alt="Motion"> | <img src="docs/screenshots/en-compare.png" width="200" alt="Compare"> |

Screenshots are from the iOS simulator with an animated demo golfer.

## Features

- **Automatic cutting:** every shot becomes its own clip. If the app is unsure, it asks **Your shot?**
- **Call it out loud:** say “keep good” or “keep miss” right after you hit, and the shot is marked.
- **Side-by-side compare:** a good shot and a miss, lined up at impact, with the clearest difference written out.
- **Motion:** a skeleton at address, top, impact, and finish, plus tempo, head movement, and body angles.
- **Easy review:** slow motion, drag to go frame by frame, and drag the ends of a clip to trim it.
- **Nothing lost:** the full video is always kept, so you can add a missed shot later.
- **Export:** one shot, a comparison, all shots in one video, or the full practice.

Works face-on or from behind, right- or left-handed, in English or Chinese.

## How it works

1. **Find:** the ball leaving its spot, the sound of impact, or a hand movement marks a possible shot.
2. **Check:** a ball near the tapped spot must vanish and leave bare ground, just as the hands come through. A ball still lying there afterwards means a practice swing, whatever was heard. A busy range is noisy, so sound only supports the rest.
3. **Learn:** the clearest shots of the day tune the app, which then checks the unsure ones and long gaps again.
4. **Cut:** each clip runs from about 1 second before the takeaway to 1 second after the finish. After a good shot it runs on for as long as you stand and watch the ball.

Everything runs on the phone, with no account and no upload. Sound is only used to find impact and hear your commands, and is never saved.

## Install

You need a Mac with Xcode, and an iPhone with iOS 17 or later.

1. Clone this repository and open `FairwayPair.xcodeproj`.
2. Under **Signing & Capabilities**, choose your own team. Change the Bundle Identifier if it is already taken.
3. Connect the iPhone, turn on Developer Mode if asked, and press **⌘R**.

With a free Apple account, the app stops opening after 7 days. Press ⌘R again to renew it.

**At the range:** stand the phone upright 2–3 m away with your whole body in view, then **tap the ball on the screen** before recording. Without a tap the app looks for the ball itself, but the analysis takes longer.

## Status

v0.3 is a personal trial version. On eight real practices, all of one right-handed golfer filmed from behind at night, it kept all 101 shots by itself and no practice swing, and asked about 13 clips that were no shots. Without any sound it kept 97. Every answer was checked against the video, but the app was tuned on these same recordings, so expect less elsewhere: in simulated practices it had never seen, it did worse (see [Tests](Tests/README.md)).

Motion data is an estimate from one camera, so compare it only with your own swings from the same angle. The app does not track ball flight.

Design details are in [SPEC.md](SPEC.md) (Chinese).

## Tests

`Tests/run.sh` runs the whole analysis and fails when it does worse than the recorded baseline. It uses real practices, which stay private, 3D practices drawn on the fly with random golfers, bays, light and phone positions, and the Blender videos of [RangeLab](https://github.com/from-idea-to-product/rangelab). Part of each is kept aside for `Tests/run.sh validate`, to see whether a change also helps where nobody tuned it. See [Tests/README.md](Tests/README.md) (Chinese).

## License

[MIT](LICENSE)

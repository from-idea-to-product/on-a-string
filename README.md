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
2. **Check:** the ball must sit still, then stay gone. Together with motion and sound, that decides if it was real, to screen out practice swings.
3. **Learn:** the clearest shots of the day tune the app, which then checks the unsure ones and long gaps again.
4. **Cut:** each clip runs from about 1 second before the takeaway to 1 second after the finish.

Everything runs on the phone, with no account and no upload. Sound is only used to find impact and hear your commands, and is never saved.

## Install

You need a Mac with Xcode, and an iPhone with iOS 17 or later.

1. Clone this repository and open `FairwayPair.xcodeproj`.
2. Under **Signing & Capabilities**, choose your own team. Change the Bundle Identifier if it is already taken.
3. Connect the iPhone, turn on Developer Mode if asked, and press **⌘R**.

With a free Apple account, the app stops opening after 7 days. Press ⌘R again to renew it.

**At the range:** stand the phone upright 2–3 m away with your whole body in view, then **tap the ball on the screen** before recording. Without a tap the app looks for the ball itself, but the analysis takes longer.

## Status

v0.3 is a personal trial version. Everything except the camera and voice has been tried in the simulator. Accuracy at a real range is still to be tested.

Motion data is an estimate from one camera, so compare it only with your own swings from the same angle. The app does not track ball flight.

Design details are in [SPEC.md](SPEC.md) (Chinese).

## License

[MIT](LICENSE)

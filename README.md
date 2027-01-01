# On a String · 留两杆

English | [简体中文](README.zh-CN.md)

**Film a bucket of balls. Get your shots already cut.**

An iPhone app for practicing golf on your own. Prop up the phone and hit. It finds each swing, cuts it from takeaway to finish, shows what sets your misses apart from your good shots, and tells you what to work on.

| All practices | One practice | One shot | Compare | What to work on |
|:---:|:---:|:---:|:---:|:---:|
| <img src="docs/screenshots/en-list.png" width="160" alt="All practices"> | <img src="docs/screenshots/en-practice.png" width="160" alt="One practice"> | <img src="docs/screenshots/en-shot.png" width="160" alt="One shot"> | <img src="docs/screenshots/en-compare.png" width="160" alt="Compare"> | <img src="docs/screenshots/en-train.png" width="160" alt="What to work on"> |

Screenshots are from the iOS simulator with an animated demo golfer and sample numbers.

## Features

**Record**
- **Set up once:** film face-on or from behind, right- or left-handed. The app remembers it, and the viewfinder shows the whole picture as large as the screen allows.
- **Call it out loud:** say “keep good” or “keep miss” right after you hit, or tap a button, and the shot is marked.
- **Automatic cutting:** every shot becomes its own clip, and practice swings are left out. If the app is unsure, it asks **Your shot?**

**Rate**
- **At your own pace:** swipe or use the big arrows. Nothing counts down, and nothing has to be tapped.
- **Say what you felt:** love it, rough, short, or off line, with or without calling the shot good or a miss. A good shot can still have been a bit short.
- **You, up close:** wherever the phone stands, the app finds you in the picture and zooms in, with room for the club and the ball.

**Learn**
- **What sets your misses apart:** each practice opens with the clearest difference between your good shots and your misses.
- **One club at a time:** pick the club before you start, or fix it afterwards. Shots are only compared with others hit with the same club.
- **Progress:** for each club, your first day next to your latest, how many shots were good, and whether the change is more than luck.
- **What to work on:** the app reads the habit that sets your misses apart and gives you one drill for it, with a short public lesson. New here? Start with three drills that suit everyone.
- **What your feeling looks like:** pick a tag, such as rough, to see those shots and how they differ from the rest.
- **Compare:** put any shot next to one of your own, even from another day. Both are lined up at impact and shown equally tall, with the numbers below.
- **Reference swing:** on the same page, switch to a pro on YouTube or to a video from your photo library, even one in slow motion.
- **Motion:** a skeleton at address, top, impact, and finish, plus tempo, head movement, and body angles.

**Keep**
- **Easy review:** slow motion, single frames, and clips you trim by dragging their ends.
- **Every practice in one list:** grouped by day, with a bar for each shot that shows how it went.
- **Nothing lost:** the full video and its sound are always kept, so you can add a missed shot later.
- **Export:** one shot, a comparison, all shots in one video, or the full practice, with or without sound. Good shots carry only a small watermark.

In English or Chinese.

## How it works

1. **Find:** the ball leaving its spot, the sound of impact, or a hand movement marks a possible shot.
2. **Check:** a ball near the tapped spot must vanish and leave bare ground, just as the hands come through. A ball still lying there afterwards means a practice swing, whatever was heard. A busy range is noisy, so sound only supports the rest.
3. **Learn:** the clearest shots of the day tune the app, which then checks the unsure ones and long gaps again.
4. **Cut:** each clip runs from about 1 second before the takeaway to 1 second after the finish. After a good shot it runs on for as long as you stand and watch the ball.

Everything runs on the phone, with no account and no upload. Only the pro swings and lessons need the internet: they play from YouTube when you open them. Sound is kept with the video, and every export can leave it out.

## Install

You need a Mac with Xcode, and an iPhone with iOS 17 or later.

1. Clone this repository and open `FairwayPair.xcodeproj`.
2. Under **Signing & Capabilities**, choose your own team. Change the Bundle Identifier if it is already taken.
3. Connect the iPhone, turn on Developer Mode if asked, and press **⌘R**.

With a free Apple account, the app stops opening after 7 days. Press ⌘R again to renew it.

**At the range:** stand the phone upright 2–3 m away with your whole body in view, then **tap the ball on the screen** before recording. Without a tap the app looks for the ball itself, but the analysis takes longer.

## Status

v0.4 is an early trial version. On eight real practices, all of one right-handed golfer filmed from behind at night, it kept all 102 shots by itself and no practice swing, and asked about 9 clips that were no shots. Without any sound it kept 101. Every answer was checked against the video, but the app was tuned on these same recordings, so expect less elsewhere: in simulated practices it had never seen, it did worse (see [Tests](Tests/README.md)).

Motion data is an estimate from one camera, so compare it only with your own swings from the same angle. The app does not track ball flight.

Design details are in [SPEC.md](SPEC.md) (Chinese).

## Tests

`Tests/run.sh` runs the whole analysis and fails when it does worse than the recorded baseline. It uses real practices, which stay private, 3D practices drawn on the fly with random golfers, bays, light and phone positions, and the Blender videos of [RangeLab](https://github.com/from-idea-to-product/rangelab). Part of each is kept aside for `Tests/run.sh validate`, to see whether a change also helps where nobody tuned it. See [Tests/README.md](Tests/README.md) (Chinese).

## Improving the detection

Every change runs through the same loop, driven by `/hone`, a Claude Code skill for measured experiments. Nothing is kept because it sounds right, only because the numbers say so.

```mermaid
flowchart TD
    A["Set a goal<br/>and what must not get worse"] --> B["Measure the baseline"]
    B --> C["Find where shots or time are lost"]
    C --> D["List 5+ different ideas,<br/>each with a prediction"]
    D --> E["Cheap probe"]
    E -->|wrong| D
    E -->|promising| F["Change the code"]
    F --> G["Tuning sets<br/>Tests/run.sh"]
    G -->|worse| H["Look at the frames"]
    H -->|code is wrong| D
    H -->|answer is wrong| I["Correct truth.json,<br/>measure the baseline again"]
    I --> G
    G -->|better, nothing worse| J["Freeze"]
    J --> K["Validation sets<br/>Tests/run.sh validate"]
    K -->|worse| D
    K -->|holds| L["Record the baseline<br/>Tests/run.sh record"]
    L --> M["New range recordings"]
    M --> A
```

| Round | Goal | Result on eight real practices |
|---|---|---|
| 1 | Trust the ball, not the sound | Practice swings kept by mistake: 9 to 0. Shots kept without any sound: 68 of 100 to 97 of 101 |
| 2 | Faster analysis | 124 s to 13 s on a Mac, 13 to 15 times faster for long practices, no shot lost |

Three rules made the difference:

- **Look at the frames before trusting a number.** 11 of the first 111 "shots" were not shots.
- **Do not tune to the validation sets.** They stopped a fast version that was perfect on the real practices but worse elsewhere.
- **Write down what failed**, so that it is not tried twice.

## License

[MIT](LICENSE)

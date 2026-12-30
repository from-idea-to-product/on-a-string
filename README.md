# On a String · 留两杆

English | [简体中文](README.zh-CN.md)

An iPhone app for practicing golf on your own. Film a bucket of balls, and it cuts out every shot for you, from just before the takeaway to just after the finish, so you can compare your misses with your own good shots. The full video is always kept, so a shot the app gets wrong can be recovered.

**v0.3 · personal trial version for the driving range · 2026-12-28**

| All practices | One practice | Motion | Compare |
|:---:|:---:|:---:|:---:|
| <img src="docs/screenshots/en-list.png" width="200" alt="All practices"> | <img src="docs/screenshots/en-practice.png" width="200" alt="One practice"> | <img src="docs/screenshots/en-motion.png" width="200" alt="Motion"> | <img src="docs/screenshots/en-compare.png" width="200" alt="Compare"> |

Screenshots are from the iOS simulator with an animated demo golfer.

## 1. Install on your iPhone

You need a Mac, a version of Xcode that supports your iPhone's iOS (16 or later recommended), an iPhone with iOS 17 or later, and a cable. Both the Mac and the iPhone need internet access the first time you sign the app. The project only uses system frameworks, so there is nothing else to install.

1. Clone or download this repository on the Mac and double-click **FairwayPair.xcodeproj**. If this is your first time using Xcode, follow the prompts to install the iOS platform.
2. Open **Xcode → Settings → Apple Accounts** (called **Accounts** in some versions) and sign in with your Apple Account.
3. Connect and unlock the iPhone, tap **Trust** if asked, and choose it as the run destination at the top of Xcode. If the iPhone then asks for Developer Mode, turn it on in **Settings → Privacy & Security → Developer Mode**, restart, and confirm.
4. Click the blue project icon on the left. Under **TARGETS → FairwayPair → Signing & Capabilities**, check **Automatically manage signing** and choose your own **Personal Team** or development team under **Team**. If the identifier is already registered, change the end of the Bundle Identifier to something unique to you.
5. Press **⌘R** to build and install. If the developer is not trusted, trust yourself in **Settings → General → VPN & Device Management**. The app appears on the Home Screen as **On a String**, or **留两杆** if the iPhone is set to Chinese. Stop it in Xcode, unplug the cable, and open it once from the Home Screen.
6. Tap **Start practice** and allow the camera, microphone, and speech recognition. Try the steps in the next section at home before going to the range.

With a free Personal Team, the app stops opening after 7 days. Connect to the same Mac and press ⌘R again with the same Team and Bundle Identifier. Check that it opens the day before you go to the range. Deleting the app deletes its local data.

**Build status:** builds without errors in Xcode 27.3 for both iPhone and the simulator. The practice list, trimming, comparison, all three exports, language switching, and moving over old practices were each tried in the simulator. Recording, marking the ball, voice commands, analysis time, and accuracy at a real range still need to be tested on an iPhone.

## 2. First practice

1. Tap **Start practice**. Stand the phone upright 2–3 m away, with your whole body and the top of your swing in view. Try to keep the next bay out of the picture.
2. Choose **Face-on** or **Behind**, choose **Right** or **Left** for your handedness, then **tap the ball in the picture**. This matters a lot for accuracy, and you need to do it for every practice.
3. Tap **Record** and hit 5–10 balls as usual, with one or two practice swings in between. To judge a shot, say **“keep good”** or **“keep miss”** right after impact (**“留好球”** or **“留坏球”** when the app is in Chinese). This is optional.
4. Tap **Finish** and keep the app on screen while it analyzes the video.
5. Answer the **Your shot?** questions at the top first, then check that the number under **All** matches the balls you hit.
6. Open any shot and check that it is complete from takeaway to finish. Tap **Motion** to see whether the skeleton follows your body.

## 3. What it does

| Part | Behavior |
|---|---|
| Practice list | Each practice is saved separately, newest first. Touch and hold to rename it, export the video, or delete it. A practice from an older version is moved in automatically |
| Recording | 1080p, 60 fps where supported, no sound. Shows the time, the voice status, and the number of good shots and misses |
| Finding shots | The sound of impact or a hand movement makes a candidate, which is then judged by motion, sound, and whether the ball left. Unsure ones ask **Your shot?** |
| Start and end | From about 1 s before the takeaway to about 1 s after the finish. If the motion is hard to see, from 5 s before impact to 4 s after. Drag the ends of the thumbnail strip to change them, or go back to the automatic ones |
| Watching a shot | Tap to play. Touch and drag left or right to go frame by frame. 1×, 0.5×, or 0.25× speed |
| Your call at the time | A voice command or button marks the latest shot in the 15 s before it. It has a microphone icon and stays the same if you change the category later. With no matching swing, the clip runs from 10 s before the command to 1 s after |
| Motion data | A skeleton at four key moments, plus backswing and downswing time, tempo, and head movement. Face-on adds hip sway and lead arm angle; Behind adds forward bend and how it changes |
| Compare | A good shot and a miss side by side, lined up at impact, with shared slow motion and frame-by-frame. Only the clearest difference is written out |
| Missed shots | Stop at the missed shot in **Full video** and tap **Add this shot** |
| Export | One shot (slow motion available), a side-by-side comparison, all shots in one video, or the full video. Save to Photos or Files, or send it |
| Language | Switch between English and Chinese with the globe icon on the first page. At first it follows the iPhone's language |

**Limits:** motion data is estimated from one camera, so compare it only with your own swings from the same angle. The app gives no score and does not say what is right or wrong. Backswing time reads consistently short, by about 0.1 s face-on and 0.2 s from behind. The skeleton only shows at the four key moments. The app does not track ball flight.

## 4. How it works

- **Recording:** HEVC at about 8 Mbps, or roughly 1.8 GB for 30 minutes. Recording will not start with less than 1 GB free, and stops early below 300 MB.
- **Sound:** only the strength of a few frequency bands is stored, about every 5 ms, to find the moment of impact. No audio is saved, and speech cannot be recovered from it.
- **Motion:** body joints are recorded about every 0.1 s while filming. Afterwards, candidates are merged, unclear ones get a quick scan, and only confirmed swings are studied closely around impact. Smaller people in the background are ignored.
- **Speed:** on a Mac, a noisy 5-minute practice went from 190 s to 19 s, and 30 minutes takes about 2 minutes. Times on an iPhone have not been measured. Export is limited by the video encoder and takes about a quarter of the video's length on a Mac.
- **Self-calibration:** the app first learns the day's delay between sound and picture, impact sound, and motion from the clearest shots. It then judges the other candidates again and searches unusually long gaps with a lower threshold.
- **Local data:** each practice is a folder in `Application Support/Rounds/<date-time>/` with the video, marks, sound strength, joints, and shots. It is excluded from backups and removed when you delete the practice.
- **Unfinished analysis:** the practice stays in the list as **not analysed yet**. Open it to start again.
- **Too many shots to confirm:** usually the ball was not marked, or your hands and whole body were not fully in view.
- **Interruptions:** if the app leaves the screen, the phone locks, or another app takes the camera, the app tries to finish and save the practice.
- **Voice:** recognized on the phone. If it is unavailable, use the buttons or mark shots afterwards. Finding shots still works.

## 5. Range test sheet

Write down the real number of balls and practice swings on paper. Record face-on and behind separately.

| Item | Goal | Result |
|---|---|---|
| Shots found, including ones to confirm | At most 5 missed per 100 balls | ____ / ____ |
| Wrong clips in the main list | At most 10 per 100 clips | ____ / ____ |
| Complete from takeaway to finish | At least 98% of correct clips | ____ / ____ |
| Calls matched to the right shot | All | ____ / ____ |
| Skeleton follows the body at all four moments | Check 10 shots | ____ / 10 |
| Analysis time | Note practice length and waiting time | ____ min / ____ min |

## 6. Source guide

The design spec is in [SPEC.md](SPEC.md) (Chinese). The Xcode project keeps its original name, FairwayPair.

| File | Role |
|---|---|
| App/FairwayPairApp.swift | Launch, camera setup, ball position, recording screen, shared button styles |
| App/RoundList.swift, Review.swift | Practice list, one practice |
| App/SwingDetail.swift, Original.swift, Compare.swift | One shot, full video, comparison |
| App/ClipPlayer.swift, Timeline.swift | Playback and frame stepping, thumbnail strip and trimming |
| App/Language.swift, *.xcstrings | Language switching, Chinese and English text |
| App/PracticeModel.swift | Screen state, permissions, analysis flow, opening and deleting practices |
| App/Capture.swift | Serial capture, video writing, clock, and interruptions |
| App/Commands.swift | On-device recognition, command matching, time conversion, reconnecting |
| App/Sound.swift, Pose.swift | Sound strength and impact sound, body joints |
| App/SwingAnalyzer.swift | Analysis of a whole practice, matching commands to shots |
| App/SwingFinder.swift, HandPath.swift | Candidates, combined judgment, swing phases, start and end |
| App/SwingMotion.swift | Motion measurements and comparison with your own swings |
| App/Swing.swift, Practice.swift | Data models, file handling |
| App/Export.swift | MP4 output for one shot, all shots, and side by side |

Apple documentation: [running on a device](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices) · [Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device) · [Personal Team limits](https://developer.apple.com/help/account/basics/about-your-developer-account/) · [on-device recognition](https://developer.apple.com/documentation/speech/sfspeechrecognitionrequest/requiresondevicerecognition) · [camera sample](https://developer.apple.com/documentation/avfoundation/avcam-building-a-camera-app)

## License

[MIT](LICENSE)

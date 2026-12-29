# Kids Category questions from App Review (Guideline 1.3)

For an app in the Kids Category, App Review can send an automated message with four questions about Guideline 1.3 and show the submission as "Rejected, 2.1.0 Performance: App Completeness" until they are answered. It did so for Tallhagen 1.0 (build 1) on 2026-11-07. The questions are whether the app includes third-party analytics, whether it includes third-party advertising, whether data is shared with third parties, and whether it collects user or device data for any other purpose.

## How to answer

In App Store Connect open Tallhagen, click App Review in the sidebar (marked red), click Resolve next to the submission under In Progress, then Reply to App Review. Paste the text below and press Reply. Do not resubmit. Apple's App Review help (Review status) says: "Resubmitting starts a new review, after which App Review can no longer reply to your previous message." Its App Store Connect help (Reply to App Review messages) likewise says you can correspond with Apple until you resubmit. No new build is needed.

The text below is the one for 1.1, build 4 (project version 14), which stores five values. For 1.0, build 1, which stores four and has no music, use the two sentences under "If the question is about 1.0 (build 1)" instead; nothing else differs. The first version of the text was checked against the source of 1.0 (build 1), Guidelines 1.3 and 5.1.4, the privacy policy as published then and the App Privacy answers, which are published as "Data Not Collected"; for build 4 the stored values, the imports, the manifest and the audio were read again in the source. The sound cues, the count notes and the music are generated in code on the device, use audio output only and collect nothing. The system boot time that spaces out the sound cues (declared in the privacy manifest since 1.1, build 3) never leaves the app. For 1.1, this sentence may be added before the sign-off: "Version 1.1 also plays quiet sound effects, counting tones and gentle background music that the app generates in code on the device; it uses audio output only, never the microphone."

Keep the text in step with `app_privacy.md`, `review_notes.md` and the privacy policy if the app ever changes. It has 3,440 characters.

## If the question is about 1.0 (build 1)

Replace one sentence of answer 3 and one of answer 4, so that the reply is true of that build:

- Answer 3: "The app itself saves only four small values, with Apple's UserDefaults in the app's own storage on the device: two settings (the chosen number range and whether sound is on or off) and the child's progress (the number of solved tasks and the stars earned on the island map)."
- Answer 4: "The four values in answer 3 are used only inside the app, to remember the two settings and to show the child's own progress."

## The reply

```text
Hello,

Thank you for reviewing Tallhagen, a Norwegian math game for children, submitted in the Kids Category (Made for Kids, ages 6–8). It contains no third-party code and makes no network connections at all. Here are our answers:

1. Does the app include third-party analytics?
No. The app contains no analytics of any kind, third-party or our own, and no crash or performance reporting. It contains no third-party code at all (no SDKs, libraries or packages); it uses only Apple's own system frameworks, and its source code imports just SwiftUI, Foundation, UIKit and AVFoundation.

2. Does the app include third-party advertising?
No. The app shows no advertising of any kind and no promotion of other apps, and it uses no ad network. It never reads the advertising identifier (IDFA) and shows no App Tracking Transparency prompt.

3. Will the data be shared with any third parties?
No. The app makes no network connections of any kind, so it cannot send data to us or to anyone else, and it shares no data with third parties. There are no accounts, no sign-in and no text fields.
The app itself saves only five small values, with Apple's UserDefaults in the app's own storage on the device: three settings (the chosen number range, whether sound is on or off and whether music is on or off) and the child's progress (the number of solved tasks and the stars earned on the island map). They contain no personal information and no user or device identifiers. The app never sends them anywhere and has no iCloud or sync feature of its own. If the iPad is backed up to iCloud or to a computer, they are part of that backup like other apps' data, and deleting the app deletes them from the iPad.

4. Is the app collecting any user or device data for purposes beyond third-party analytics or third-party advertising?
No. The app collects no user or device data for any purpose. The five values in answer 3 are used only inside the app, to remember the three settings and to show the child's own progress. The app asks for no permissions (no camera, microphone, photos, location, contacts or notifications), never asks for a name, age or any other personal information, records no audio and reads no device identifiers. Spoken Norwegian uses Apple's on-device speech synthesis.

How the app meets Guideline 1.3:
- No links out of the app, no sharing, no purchases or subscriptions, no rating prompts, no notifications, no social features and no content from the internet. With nothing to gate, the app has no parental gate.
- No third-party analytics or advertising, and the app sends no personal or device information to anyone.
- Children's privacy laws (such as COPPA and the GDPR): the app asks for no personal information, collects none and sends nothing off the device, so no data about a child reaches us or any third party. The privacy policy explains this to parents.
- App Privacy in App Store Connect: "No, we do not collect data from this app" (the product page preview shows "Data Not Collected"). The app's privacy manifest (PrivacyInfo.xcprivacy) declares no tracking and no collected data types.
- Privacy policy: https://riversen.github.io/Tallhagen/privacy.html
  In the app, Settings (Innstillinger, the gear button on the home screen, section Personvern) shows this address in full for parents. It is plain text on purpose, neither a link nor selectable, so a child cannot leave the app from it.

Kind regards,
Roy Iversen
```

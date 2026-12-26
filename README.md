# Smart Keyboard

An iPhone keyboard with the usual keys plus three extras, powered by OpenAI:

- **Proofread** fixes spelling, grammar and punctuation, and nothing else.
- **Rewrite** makes the text clearer and smoother.
- **Mic** turns speech into text without leaving the app you are in.

It shows which model is working, such as "Proofreading - GPT-6.3 Astra low /fast".

<img src="docs/keyboard.jpg" alt="Smart Keyboard with Proofread, Rewrite and mic buttons, and the model name shown while proofreading" width="600">

## Install it on your iPhone

You need a Mac with Xcode 16 or later, an iPhone on iOS 17 or later, and an [OpenAI API key](https://platform.openai.com/api-keys).

On an iPhone Duo, use Xcode 27.1 or later. iOS only gives apps the full screen there when they are built with it.

1. Clone the repo and create your private key file:

   ```sh
   git clone https://github.com/diegocp01/smart-keyboard.git
   cd smart-keyboard
   cp Config/Secrets.example.xcconfig Config/Secrets.xcconfig
   open Config/Secrets.xcconfig
   ```

2. Replace `YOUR_OPENAI_API_KEY_HERE` with your key. You can also skip this and paste the key into the app later.
3. Open `SmartKeyboard.xcodeproj`. For both **SmartKeyboard** and **SmartKeyboardExtension**, go to Signing & Capabilities and pick your team.
4. Connect your iPhone, select it at the top of Xcode, and press Run.
5. In the Smart Keyboard app, tap **Allow the microphone**.
6. Tap **Open Settings**, then Keyboards. If you land on the main page, go to Apps, then Smart Keyboard. Turn on **Smart Keyboard** and **Allow Full Access**.
7. In any app, hold the globe key and pick **Smart Keyboard**.

With a free Apple account the app stops opening after 7 days, so press Run again. A paid developer account avoids that.

If Xcode says the bundle ID is taken, add `BUNDLE_ID = com.yourname.SmartKeyboard` to `Secrets.xcconfig`.

## Keep your key safe

- `Config/Secrets.xcconfig` is ignored by git. Never put your key in any other file here.
- A key from that file is built into the app, so don't share the built app. A key pasted into the app is kept in the iPhone's Keychain instead.
- Set a monthly spending limit in your OpenAI account.

## Good to know

- With text selected, Proofread and Rewrite change only the selection. With nothing selected, they change the text iOS shows the keyboard around the cursor, which can be just part of a long message.
- iOS can also shorten what a keyboard sees of a very long selection. Work a few paragraphs at a time, and use **Undo** if a result looks wrong.
- Text goes to OpenAI only when you tap Proofread or Rewrite, and audio only when you dictate. Requests ask OpenAI not to store the text response.
- iOS switches to Apple's keyboard in password fields, and some apps, such as banks, block other keyboards.
- Apple gives keyboards no direct mic access. The mic works through a hidden web view, an unofficial method that a future iOS update could break.
- Use the mic in the row with Proofread and Rewrite. The mic below the keys belongs to iOS and uses Apple's dictation.
- For emoji, tap the globe key.
- Swipe typing and word suggestions are not included, because Apple doesn't share its own with other keyboards.

## Change the models or prompts

Everything is in [`Shared/Settings.swift`](Shared/Settings.swift). Defaults: `gpt-6.3-astra` in Fast mode for text and `gpt-transcribe` for speech.

## Project layout

| Folder | What's in it |
| --- | --- |
| `App` | Setup app |
| `Keyboard` | The keyboard itself |
| `Shared` | OpenAI client, API key, settings |
| `Config` | Build settings and the key placeholder |
| `Tests`, `UITests` | Automated tests |

<img src="docs/HoldMic.png" width="104" alt="HoldMic">

# HoldMic

HoldMic is a menu bar app for macOS 14 or later. Use one shortcut to control one or more microphones. Hold the key to talk, hold it to mute, or press it to toggle. HoldMic never records audio, changes audio output, or requires administrator privileges.

**HoldMic controls selected microphones and any devices still awaiting recovery.** It leaves the default macOS input unchanged. On first launch, no mics are selected. **End any active calls before testing.** When HoldMic is enabled, selecting a mic immediately sends a mute request. The defaults are **Push to Talk**, **Right Option**, and a 150 ms release delay.

## Using a virtual microphone

In the menu and Settings, **Default** marks the current macOS default input. **Virtual** means Core Audio identifies the device as virtual. A mic can have both labels. Changing the system default leaves your selection in HoldMic intact, and your calling app may use its own input.

For example, if AuRou gets its audio from **External Microphone**, you can keep **AuRou Virtual** as the input in macOS or your calling app. In HoldMic, select **External Microphone** under **Microphones to control**. If AuRou uses several mics, select each one you want to control.

Muting a physical mic can affect every app using it. Other sources in the AuRou mix may still be audible. HoldMic cannot detect how AuRou routes audio internally. Listen at the receiving end to check whether the actual audio path respects the device's mute or gain settings.

## Build and run

Use `xcode-select` to select an Xcode installation with Swift 5.9 or later and the macOS 14 SDK or later. HoldMic has no third-party dependencies. Run these commands from the repository root.

```sh
./Scripts/swiftpm build
.build/debug/mic-inspect
./Scripts/swiftpm test
./Scripts/build-app
open dist/HoldMic.app
```

- `mic-inspect` is read-only. An asterisk (`*`) marks the default input. Each `main` or `chN` line shows mute and volume. The markers mean writable (`rw`), read-only (`ro`), property unavailable (`—`), or read failed (`?`).
- `build-app` builds a release for your Mac's architecture, creates an `LSUIElement` bundle, signs the embedded helper and app ad hoc, and verifies both signatures. Set the `CODE_SIGN_IDENTITY` environment variable to use an existing signing identity. Local builds are not notarized.
- Run the app bundle so macOS can identify it when granting permissions. Keep it at a stable path. You may need to grant permissions again after rebuilding with an ad hoc signature.
- The app icon is included in `Resources/HoldMic.icns`. If you edit the Core Graphics drawing in `Scripts/DrawIcon.swift`, run `./Scripts/make-icon` before repackaging the app.

## Using HoldMic

The first time you open Settings after launch, HoldMic shows **General** if you have selected mics and **Microphones** otherwise. Reopening Settings returns to the last tab you used during that session. **Enable Input Monitoring…** always opens **Controls**.

The badge on **Microphones** counts all selected mics, including disconnected ones. It disappears when the selection is empty. Click the microphone status at the top of any tab to open **Microphones**.

1. **Select your microphones.** In the HoldMic menu or **Settings… → Microphones**, select one or more mics. They share a shortcut and mode. Manually selecting another mic while HoldMic shows **Unmuted** sends a mute request to the whole group. While enabled, HoldMic mutes a connected mic before asking whether to deselect it and restore its original settings. Cancel keeps it muted and selected. If HoldMic cannot verify mute, it reports an error, keeps your selection and skips the restore prompt. This also applies when returning to your saved group from **Control all microphones** or Privacy Mode. Offline deselection keeps its originals. On reconnect choose **Restore** when ready, even while Disabled.

   Turn on **Control all microphones** in **Settings… → Microphones** to include every mic that HoldMic can mute. When HoldMic is enabled, turning on this switch directly requests mute for the group. New and returning mics then follow the group. **If the group is unmuted, HoldMic can unmute new and returning mics automatically** after verifying that each one is muted. The same shortcut and mode apply, and the individual checkboxes are locked. Turn the switch off to return to your saved choices. HoldMic asks before restoring any additional connected mics because this can unmute them. While HoldMic is enabled, turn off the switch before using **Restore** for a mic awaiting restoration.
2. **Grant Input Monitoring access.** Choose **Enable Input Monitoring…** from the HoldMic menu, or click **Request Access** under **Settings… → Controls → Input Monitoring**. Turn on HoldMic in **System Settings → Privacy & Security → Input Monitoring**. Quit and reopen HoldMic if macOS asks. If access is already on but you see **Limited access** or **Shortcut unavailable** after a rebuild, quit HoldMic, remove its old entry from Input Monitoring, add the current `dist/HoldMic.app`, enable it, and reopen the app. HoldMic does not need to open a microphone recording stream.
3. **Choose a shortcut.** For **F5**, go to **Settings… → Controls → Global shortcut → F keys → F5**. You can also select **Right Option** or **Fn / Globe**, or click **Record…** to capture a single key or a key combination. Press Esc to cancel recording. If your keyboard uses the function row for system actions, hold Fn to send the F key. HoldMic leaves your macOS function key settings unchanged.
4. **Choose a mode.** Go to **Settings… → Controls → Mode**. HoldMic requests mute when you enable it or change modes. Choose **Unmute** from the menu to talk without holding a key.
   - **Hybrid** lets you hold the key to talk. When you let go, the mics mute after the **Release delay** shared with Push to Talk. You can also tap once to stay unmuted and tap again to mute immediately.
   - **Push to Talk** opens the mics while you hold the key and mutes them after a configurable delay of 0–2 seconds when you release it.
   - **Push to Mute** starts muted. Press and release once to unmute. Then hold to mute and release to unmute again.
   - **Toggle** switches between unmuted and muted once per press.
5. **Block or restore your mics.** Choose **Block Selected Mics** to keep the mics muted and lock the shortcut. With Privacy Mode off, you can still change the selection or turn **Control all microphones** on or off. Newly selected mics are blocked immediately. Removing a mic follows the same confirmation flow and can unmute it. The group stays locked even when empty. **Unblock** unlocks the shortcut and leaves the selected mics muted.

   **Disable and Restore** stops the shortcut. **Quit and Restore** exits HoldMic. Both commands authorize restoring original mute and gain settings for **all connected mics with saved settings**, including those waiting for restore outside the group. **This can unmute them.** Offline mics keep their saved settings and still require a restore decision when they reconnect. Both commands work while Blocked and remember the lock for the next enabled session. Only **Unblock** clears it.

### Dual mute

Dual mute uses the microphone's mute control and sets its gain to zero when supported. **Block** always requests both. For ordinary muting, go to **Settings… → Microphones** and turn on **Use dual mute every time** under each mic that needs it.

Turn on **Use dual mute for all selected microphones** to cover the whole group, including mics you select later. HoldMic checks and locks the dual mute box for each selected mic. Turn the switch off to bring back your saved choices. With Privacy Mode off, this switch and **Control all microphones** work independently.

- **Dual muted** means HoldMic has confirmed both mute and zero gain across all channels.
- If a mic supports only one method, HoldMic uses it and shows **Muted** once confirmed.
- If the mic supports both methods but a write or verification fails, check the **Error** status.

Unblocking leaves the mics muted. When you unmute or restore the mic, HoldMic uses the gain it saved before making changes. If it could not read the original gain, it still requests mute using available controls. The menu warns that the original gain cannot be restored. Check the gain manually before your next call. Deselecting a mic also clears its dual mute preference.

### In Use By

Open **In Use By** below the microphones in the HoldMic menu to see which apps are using each input. The count includes each app once, even if it uses several microphones. HoldMic checks Core Audio once a second while the menu is open, including for inputs you haven’t selected. It never opens a recording stream.

An app can keep a muted mic open. Its presence here doesn’t tell you whether anyone can hear you. Browsers may appear under the browser’s name or a helper process. HoldMic can’t identify individual tabs or trace audio through a virtual mixer. **No apps detected** means the scan found no active inputs. If Core Audio can’t provide a complete list, the menu flags missing details.

### Menu bar icon

The icon summarizes the state of the selected, connected mics. If HoldMic cannot verify one mic, open the menu to check each mic's status. The others still receive commands.

In **Settings… → Appearance → Menu Bar Icon**, choose one of six styles and set **Symbol** to **Microphone** or **Waveform**. The default is **Corner Dot** with **Microphone**. Each style shows **Unmuted** and **Muted** side by side. Use **Preview** to see the menu bar icon and the on-screen status together. With the HUD off, the preview still shows the menu bar icon. Changes take effect immediately and persist across launches.

The red **Unmuted** indicator stays steady while you hold to talk and during the release delay. When the mic stays open hands-free, the indicator blinks once per second by default. Set **Hands-free Unmuted** to **Steady** to turn off blinking. The macOS **Reduce Motion** setting also keeps the indicator steady. The waves in the mic icon are decorative. HoldMic never measures audio levels.

| Menu bar icon | Meaning |
| --- | --- |
| Hollow mic, mic with two z’s in Outline, or short waveform | **Idle**. No mics are selected. |
| Mic with sound waves or a waveform, with a red accent | **Unmuted**. At least one selected mic is unmuted. If some are muted, the menu shows both counts, such as **1 Unmuted · 2 Muted**. |
| Mic or waveform with a diagonal slash, red in Rounded and Badge | Mute confirmed. The menu shows **Standby** while Push to Talk waits for a key press, or **Muted** otherwise. |
| Amber padlock | **Blocked**. Mute is confirmed and the shortcut is locked. |
| Mic with a red slashed capsule, or a red slashed circle in Badge style | **Disabled**. The shortcut is off and restored mics may be open. HoldMic still requests mute for mics waiting for restore, including when they reconnect. |
| Exclamation mark inside the mic or on an orange badge | **Error**. HoldMic could not verify a mic's state or encountered a problem during restoration. A restore error takes priority over Disabled. Open the menu for details. |
| Question mark inside the mic or on a badge | **No Mic**. All selected mics are disconnected. |

## Launch at login

Open the packaged `HoldMic.app` from a stable path and turn on **Settings… → General → Launch at Login**. If macOS asks for approval, click **Open Login Items…** and allow HoldMic. Turn the setting off to unregister the app. When launched at login, HoldMic respects the saved Disabled and Blocked states and follows the same crash recovery process.

## On-screen status and sounds

In **Settings… → Controls → Sounds**, turn on **Play sounds** to hear a cue after HoldMic confirms each change. Sounds are off by default and work independently of the HUD. If you use speakers, the mic may pick up the sound when it opens.

Choose **Mute sound** and **Unmute sound** separately. They default to **Basso** and **Tink**, respectively. Click the play button next to either choice to preview it without changing the mic state. Select **None** to silence just that cue. HoldMic remembers both choices across launches.

**Show on-screen status** is on by default in **Settings… → Appearance → On-Screen Status (HUD)**. Use **Visibility** to choose how long the heads-up display (HUD) stays on screen.

- **Auto** (default) shows **Unmuted** while you hold to talk and during the release delay, or **Muted** while you hold to mute. Other changes appear briefly.
- **While unmuted** adds to Auto by keeping the HUD on screen as long as at least one selected mic is unmuted. This includes Toggle and Push to Mute modes and **Unmute** from the menu.
- **Always** keeps the HUD on screen in every state, including Idle and Disabled.

Changes take effect immediately and persist across launches. Turning off **Show on-screen status** hides the HUD and preserves your visibility choice.

**Blocked** appears only after HoldMic confirms mute. Until then, **Shortcut locked** in Controls only means the shortcut cannot open the mics. If you see **Error** or **No Mic**, open the menu to check each mic. The HUD ignores clicks and never takes focus.

The HUD uses the same icon style, symbol, and blink setting as the menu bar. Colors adapt to the background. If one mic is unmuted and another has an error, both icons stay **Unmuted**. HUDs with text widen to show **Unmuted · Error** on one line.

Under **Position**, choose **Menu Bar** for a rounded popover pointing to the HoldMic icon on its display. If the icon is hidden or you turn off **Menu Bar**, HoldMic returns to the last grid position and style you picked.

The six grid positions apply to each display. The default is **Top center**. HoldMic keeps the HUD clear of the menu bar, camera housing, and Dock.

Choose **Flat**, **Frosted Glass**, **Liquid Glass**, or **Compact Glass** under **Style**. Your choice stays the same when you move the HUD between the menu bar and any of the six screen positions. **Compact Glass** gives you a smaller popover at the menu bar or just an icon and three bars on the grid. The animated bars indicate that the mic is unmuted. They do not measure sound levels.

Drag **Size** to scale both HUDs from 60% to 150% in 5% steps. The reset button restores 100%. The menu bar icon itself stays the same size. Use **Preview** to check the result without changing the mic state.

**Liquid Glass** and **Compact Glass** require macOS 26 or later and a build made with Xcode 26 or later. Both use the system glass material in the HUD and its preview. Adjust Liquid Glass in **System Settings → Appearance** on supported versions of macOS. Liquid Glass is the default when available. Otherwise, the two options are disabled and HoldMic uses **Frosted Glass** by default. If your saved style is unavailable, HoldMic shows Frosted Glass and keeps your preference for a future upgrade. **Flat** stays dark and Frosted Glass stays light.

## If the icon stays the same when you hold the shortcut

For Right Option, **Only when pressed alone** is on by default. Push to Talk and Hybrid wait 100 ms before opening the mics during a hold. In Hybrid, a shorter tap opens the mics on release. Toggle opens them on key release. Pressing another key while holding Right Option cancels the action and immediately mutes the mics, even if you're speaking. If you often type while talking, use a dedicated F key or turn this option off. With limited access, HoldMic can miss key combinations. If you press the second key after 100 ms, the mics may open briefly.

Open **Settings… → Controls → Input Monitoring** and hold your shortcut. When HoldMic detects it, you'll see a message such as **F5 held** or **Right Option ⌥ held**. The **Unmuted** status at the top of the window appears only after Core Audio confirms the mics are open. If you see a Secure Input warning, leave the password field and try again.

Without Input Monitoring permission, all modes support two fallback options.

- **Right Option** works if macOS reports the right-hand key's state separately. With **Limited access**, HoldMic may miss very short presses.
- **F1–F20** shortcuts can be registered directly with macOS. A message such as **F5 registered with macOS** confirms registration. macOS may reserve the key for HoldMic. To share it with Discord or another app, grant Input Monitoring access so HoldMic can listen passively. **Shortcut unavailable** means HoldMic currently has no way to detect the shortcut.

To check the permissions of a specific app bundle without changing mic settings or requesting access, run the following commands. Launch Services opens the bundle in diagnostic mode. The app prints the results and exits.

```sh
report="$(mktemp /private/tmp/holdmic-diagnostics.XXXXXXXX)"
open -n -g -W --stdout "$report" dist/HoldMic.app --args --check-shortcut
cat "$report"
```

With full access, `Input Monitoring granted` and `Keyboard event tap enabled` both report `true`, and `Session` reports `ready`. This check does not test a physical key press.

## Safety limits

**HoldMic cannot guarantee silence.** Other software can unmute a mic or raise its gain. HoldMic listens for changes and reapplies mute, but there is a delay. Audio may get through when you connect or reconfigure a mic. This can also happen if HoldMic stops receiving change notifications, hangs, or crashes. For sensitive calls, use a hardware mute switch as well and verify silence at the receiving end.

- HoldMic uses the device's own controls. It installs no driver, creates no virtual mic, and uses neither hog mode nor audio stream processing. Other apps can still open the device. **If Zoom, Meet, or Discord uses a different mic, that mic can still transmit audio while HoldMic shows Muted or Blocked.** Check the actual input used by your calling app or mixer.
- If mute or volume controls cannot cover all channels, the device appears dimmed with **No mute or gain control**. If a selected mic loses these controls, HoldMic shows **Error**. Some devices map a volume scalar of zero to a minimum gain that is still audible. HoldMic never measures the audio signal.
- Sleep, switching users, locking the screen, Secure Input, a missed key release, or losing the event tap can interrupt speech. Screen lock detection combines session and display signals, window metadata and best-effort lock notifications. Its reliability varies by macOS version. Test it on your Mac. Holding a key continuously for 120 seconds also triggers mute.
- HoldMic stores recovery data in `~/Library/Application Support/HoldMic/recovery.json`. An interrupted enabled session first requests mute or reapplies Blocked. In Default mode, review the result before choosing **Continue Using HoldMic** or **Restore and Disable**. An unfinished restore waits for an explicit decision. HoldMic migrates saved microphone levels and mute states to journal v2. Older builds cannot read this format. If the file is corrupt or changes unexpectedly, HoldMic stops writing to all devices and warns that microphones may be open. Use hardware mute or mute in your calling app. Keep the file until recovery is complete.
- Before testing an older build, end all calls, finish pending restores in the current build, and quit HoldMic. Check that the helper has exited. Use a separate macOS account with a test mic and leave the v2 file in the original account.
- HoldMic remembers your mic selection across launches.

## Testing on real hardware

Make a test call to a second device or use a playback test. Leave your calling app unmuted while testing HoldMic. Where supported, try both **System Default** and the specific mic by name. Check each box after verifying that the listener hears your voice while unmuted, hears nothing while muted, and can hear the last word in full. Run a separate test with the calling app's automatic gain control enabled.

| App | Built-in mic | USB mic | AirPods |
| --- | --- | --- | --- |
| Zoom | ☐ | ☐ | ☐ |
| Google Meet | ☐ | ☐ | ☐ |
| Discord | ☐ | ☐ | ☐ |

- [ ] Record the mute and volume values with `mic-inspect` before opening HoldMic. Check the menu and verify that there is no Dock icon. Confirm that speaker settings and the default output stay unchanged.
- [ ] Keep AuRou Virtual as the default input and select the physical mic that feeds AuRou. Hold and release the shortcut. Check the audio at the receiving end and verify that the default input stays the same.
- [ ] Select mics A and B and leave C unselected. Change the input in System Settings. Unplug B once while talking and again while muted. Verify that A still works and C stays untouched. Reconnect B and check its state. Test AirPods as they switch to call mode.
- [ ] Turn on **Control all microphones**. Connect and reconnect a non-default mic while the group is muted, unmuted and blocked. Check that it follows the group. Repeat with Privacy Mode on. Outside a call, turn on Privacy Mode while unmuted and try **OK** and **Mute All** separately. After **OK**, verify that another mic stays muted until you mute the group and unmute it again.
- [ ] With Privacy Mode off, change the selection while blocked. Try Cancel and confirm separately, remove the last mic, then add it back. Verify that newly selected mics are blocked and that only **Unblock** releases the lock. With Privacy Mode on, verify that you must unblock before turning it off.
- [ ] In Standby, change mute or volume from another app and watch HoldMic reapply mute. Check that inputs without suitable controls appear dimmed. Deselect each mic and verify that its original values return. Quit and reopen HoldMic to check that it remembers the selection, even when empty.
- [ ] Test all modes while using another app and while the menu is open. Try Right Option, Fn, and a custom key combination. Deny and then restore Input Monitoring permission. In Hybrid, tap once and confirm the mics stay unmuted, then tap again to mute immediately. In Hybrid and Push to Talk, check that releasing after a hold respects the release delay. Try pressing again during the delay. Hold the key to check auto-repeat.
- [ ] Block the mics, try all shortcuts, and change modes. Confirm that unblocking leaves the mics muted. Test sleep, locking from the Apple menu and with ⌃⌘Q, switching users, and unplugging the keyboard while holding the shortcut. Check the mic state when you return.
- [ ] In **Appearance**, try each **Visibility** option. Check that the explanation updates with each selection. Turn **Show on-screen status** off and back on, then relaunch HoldMic. Verify that the selection persists.
- [ ] Keep a deselection prompt open across the release delay. Check that the remaining mic mutes on time. If one mic fails, check that the other still responds and that **While unmuted** keeps **Unmuted · Error** visible on a HUD with text.
- [ ] Compare `mic-inspect` values before and after **Disable and Restore** and **Quit and Restore**. Include a mic with different gain levels across channels. Outside a call, interrupt HoldMic, relaunch it, verify mute before recovery, and check each restored UID after explicit confirmation.

Unit tests use simulated devices for writes. The Core Audio integration test only reads the device list and registers listeners. The checklist above still requires real devices and calling apps.

## Privacy & Safety

Turn on **Privacy Mode** in **Settings… → General** to keep **Control all microphones** and **Use dual mute for all selected microphones** on and locked. Only the switch from off to on prompts you if microphones are unmuted. Choose **Mute All** to mute the group, or **OK** to keep just the listed microphones unmuted. Both choices leave Privacy Mode on. After **OK**, other mics stay muted, including those you connect or reconnect. To include all mics, mute the group, then unmute it.

While Privacy Mode is on, **Microphones** shows **Managed by Privacy Mode** above the locked settings. Click **Manage in General** to open **Privacy & Safety**.

The menu shows a blue shield while Privacy Mode is on. **Protected** means crash protection is active and HoldMic has confirmed that all selected microphones are muted. The label changes to **Privacy On** when a mic is unmuted, mute is unconfirmed, a restore is pending, or crash protection is unavailable.

Turn off Privacy Mode to return to your saved switches and individual microphone choices. HoldMic asks once before restoring any additional connected mics, which can unmute them. Unblock before turning off Privacy Mode.

Privacy Mode is off by default and works independently of Launch at Login. Its best-effort protection preserves mute and the original settings after system termination. **Disable and Restore** and **Quit and Restore** can still open the microphone.

An embedded helper runs only while Privacy and HoldMic are enabled with at least one selected input that is not waiting for restore. A blocked or temporarily disconnected input still qualifies. If every selected mic is waiting for restore, the helper stays off. After a crash it can only request mute and zero gain on selected mics outside the restore queue. It never restarts HoldMic. macOS may terminate both processes, and some devices reset before HoldMic opens again.

If the helper fails to start or stops running, microphone controls keep working. HoldMic retries after 0.5, 2 and 5 seconds. Each successful handshake resets the retry count. If all three retries fail, choose **Retry** under General or **Retry Crash Protection** in the menu.

On launch after interruption, Privacy checks mute and reports the result in the menu. Default mode asks you to continue or restore and disable. If the system ends the session before you choose, HoldMic keeps the decision pending and asks again on the next launch. The shortcut stays off until then.

## Recovery and reconnect

A known logout, shutdown or restart normally restores connected controlled inputs. This automatic restore excludes mics waiting for your decision. Blocked takes priority and preserves mute and originals. Sleep, session loss, a cancelled shutdown and unknown termination request mute. Hardware can reset before HoldMic runs again.

If macOS changes the number of input channels while a mic stays connected, HoldMic can keep using the same device-wide mute and gain controls. It must have verified mute on that connection before the change. HoldMic verifies mute again before accepting the new channel count and keeps the original settings for restore.

HoldMic cannot apply a new channel count across a disconnect or restart, or when the saved settings include individual channels. In these cases, it keeps the original settings and reports an error. **Mute in your calling app or use hardware mute** until HoldMic can confirm mute again. Returning to the original input format lets HoldMic recheck the saved settings.

A new or returning input must be muted and verified before it can open. If the device needs time to confirm mute, HoldMic waits for readback on that same connection. If verification fails, HoldMic reports an error for that mic and does not ask it to open. Other mics keep working. HoldMic never automatically unmutes mics waiting for restore.

- With **Control all microphones** on, including in Privacy Mode, new and returning mics follow the group’s unmuted, muted or blocked state. Automatic unmuting does not depend on the default input or a timer. If you chose **OK** to keep mics unmuted when turning on Privacy Mode, other inputs stay muted until you mute the group and unmute it again.
- With **Control all microphones** off, HoldMic leaves unselected mics alone except those waiting for restoration. HoldMic can automatically unmute a returning selected mic only if another mic is still unmuted and the returning mic becomes the macOS Default Input within three seconds of reconnecting. HoldMic never changes the default.

A mixed group shows the **Unmuted** icon and counts for selected mics. **Mute** affects the whole group. **Unmute** sends a new request to eligible connected devices. The session ends when the last unmuted input disconnects.

Run `./Scripts/characterize` for the hardware-free checks with the macOS Command Line Tools.

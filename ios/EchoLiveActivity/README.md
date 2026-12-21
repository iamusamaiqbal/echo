# Echo Live Activity (iPhone)

Shows the reply on the Lock Screen and in the Dynamic Island:

| Step     | Icon (SF Symbol)        | Colour |
|----------|-------------------------|--------|
| Thinking | sparkles (pulsing)      | light blue |
| Writing  | text.bubble.fill        | blue   |
| Paused   | pause.circle.fill       | orange |

iPhones don't let apps use the GPU in the background, so when you leave
Echo mid-reply the activity switches to **Paused** ("Tap to finish").
Tapping it opens Echo, and the reply carries on from where it stopped. When
the reply is done, the activity goes away.

The app side is already in place: `ReplyActivityBridge` in
`Runner/AppDelegate.swift`, `NSSupportsLiveActivities` in `Info.plist`, and
`lib/services/reply_notifications.dart`. The one thing that needs a Mac is
adding the widget extension that draws it:

1. Open `ios/Runner.xcworkspace` in Xcode.
2. **File → New → Target… → Widget Extension.** Name it `EchoLiveActivity`,
   tick **Include Live Activity**, untick Configuration App Intent, and
   finish. Choose **Don't Activate** if Xcode offers to switch schemes.
3. Set the extension's **iOS Deployment Target** to 16.4, the same as
   Runner.
4. Delete the Swift files Xcode generated in the new `EchoLiveActivity`
   group. Then drag `ios/EchoLiveActivity/EchoLiveActivity.swift` into that
   group, with only the `EchoLiveActivity` target ticked.
5. Check that Runner's **Build Phases → Embed Foundation Extensions** lists
   `EchoLiveActivity.appex`. If **Thin Binary** comes before it, drag
   **Embed Foundation Extensions** above **Thin Binary**, otherwise Flutter
   builds fail with a dependency cycle.
6. Signing: pick the same team for the extension. Its bundle ID becomes
   `com.backslash.echo.EchoLiveActivity`.
7. Build and run on an iPhone with a Dynamic Island. Ask something long,
   lock the phone, and you'll see the activity.

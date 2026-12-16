# Converse360 mobile 1.6.5 (build 12), ready for retest

Download: http://143.110.250.207:7004/
Direct APK: http://143.110.250.207:7004/converse360-staging-1.6.5.apk
SHA-256: cc7fa84def7827bad4de998265f1b9cfe8488db977078540a9f9ed6135039fd7

Install it over 1.6.4. The staging backend is unchanged: this build only changes the app.

## Fixed from the 1.6.4 retest

- **QA-07, fingerprint lock:** Cancel and Back now close the prompt and leave you on the Converse360 lock screen, with **Unlock** and **Sign out**. The prompt no longer comes straight back. After too many wrong fingers, Android still asks for the phone's PIN, which is Android's own way to recover.
- **N-11:** the lock now also appears when the app is fully closed and reopened, and after more than 30 seconds in the background. It still doesn't appear right after signing in with your password.
- **Offline messages:** with no internet, a screen now says "No connection. Check your internet and try again." within about 20 seconds, instead of spinning for minutes. If the Inbox already has chats loaded, it keeps showing them, with "Could not refresh" above the list.
- **QA-23:** the Audience tab shows "Hot leads - all channels" with a normal dash. The same fix covers the automation, flow and AI agent lists.
- **N-09:** More shows "version 1.6.5". Support requests now report the right version too.
- **N-10:** My profile shows "Campaign Manager · Approver" for the Test Campaign Manager, the same as the More card.
- **N-12:** TalkBack reads the seats card as "3 of 10 seats", without the percentage.

## Please retest

- **QA-07:** Cancel, Back, and 6 wrong fingers, on the Test Campaign Manager account.
- **N-11:** fully close and reopen the app. Separately, leave it in the background for about 70 seconds and return.
- **Offline:** Inbox, Team and Quick replies with Wi-Fi and mobile data off.
- **QA-23, N-09, N-10, N-12:** as reported.

## Needs a different check, not a code change

- **C2-16:** Flutter gives a search box its name as Android "hint text". TalkBack reads it, but the accessibility-tree dump only looks at content descriptions, so it will always mark the field "NAF". Please do the TalkBack listen check: turn TalkBack on, tap the Inbox search box, and listen for "Search chats".
- **QA-14:** to test the email fallback, the workspace needs a teammate with no full name. Please add one or ask us to set one up.

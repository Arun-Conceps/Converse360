# Converse360 mobile 1.6.4 (build 11), ready for retest

Download: http://143.110.250.207:7004/
Direct APK: http://143.110.250.207:7004/converse360-staging-1.6.4.apk
SHA-256: 1dd4e6ad9d547340bf68f259f537d6534d57893a61ce5ababe0f960a9fb0c83e

Install it over the previous build. If Android asks, allow "Install unknown apps" for your browser. The staging backend is updated too.

## Fixed from the 1.6.2 retest

- **C2-02:** live-filter segments now match correctly. "Hot leads — all channels" shows 8 contacts and "Modular kitchen interest" shows 5. If a segment's rules can't be read, the campaign wizard says so instead of showing a silent 0.
- **QA-23, dashes shown as bars:** fixed everywhere you listed. That covers the Inbox preview, wizard template text, the Analytics range chip, the date picker title, segment names, and the "- 0" signs on the Eligibility card.
- **C2-16:** TalkBack now announces the Inbox and Contacts search boxes by name.
- **N-04:** the duplicate "Open conversations" row in the Team member sheet is removed.
- **N-05:** Team counts update straight after an assign, transfer or close.
- **N-06:** in landscape, the Inbox header keeps the "Workspace:" line.
- **N-07:** the chat header shows the department.
- **N-08:** a chat no longer flashes "Unknown" before the contact name.
- **QA-05:** a bad email with an empty password now reports both problems together.
- **QA-08:** the "Monsoon offer — hot leads" numbers now add up (8 recipients, 8 sent, 0 failed), and the report says "1 message" for one.
- **QA-13:** Analytics also shows "Waiting right now: N (as on Home)" next to "Unanswered in this period".
- **QA-24:** an empty support-ticket reply shows "Type a reply first."
- **QA-28:** Back returns to the previous tab.
- **QA-33:** "Response time by teammate" shows teammates by name.

## Also improved in this build

- **Error messages:** when something fails, including with no internet, the app shows a plain message such as "No connection. Check your internet and try again." instead of technical error text.
- **QA-07, fingerprint lock:** the lock screen explains why it's still locked, such as too many attempts, and has a Sign out button. If the phone's fingerprint and screen lock are removed, the app no longer stays locked for good.
- **QA-14:** teammates without a name show their email, and notes by someone who left the workspace show "Former teammate".

## Please retest

- **QA-04:** change password.
- **QA-06:** the profile photo saves as soon as it's picked.
- **QA-07:** fingerprint lock: cancel, too many attempts, and no fingerprint set up.
- **QA-14:** names shown for teammates without a full name.

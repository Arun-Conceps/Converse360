# Converse360 mobile 1.6.6 (build 13), ready for retest

Download: http://143.110.250.207:7004/
Direct APK: http://143.110.250.207:7004/converse360-staging-1.6.6.apk
SHA-256: c4d4f87c7b2325c040d041a85bb6e71e1c6511494950a439824f49b2a2a5b532

Install it over 1.6.5. The staging backend is unchanged.

## Fixed from the 1.6.5 retest

- **N-11, during a phone call:** the app lock now also starts its 30-second timer when a call screen or another app's pop-up covers Converse360. Before, only going to the home screen or locking the phone started it.

## Set up for QA-14

- **Test Agent (agent.test@conceps.in) now has no full name.** Please check:
  - Team & access: the teammate shows as agent.test@conceps.in.
  - More → Analytics → Response time by teammate: the same email.
  - An internal note written by Test Agent: the author shows as the email.
- We'll put the name "Test Agent" back after this retest, so please tell us when you're done.

## About the two prompts on one reopen

The app can't ask for a second fingerprint prompt while one is open. The two windows in the window list are most likely Android's own pair for one prompt (the dialog and its dimmed background). If you ever see two prompts one after the other on screen, please tell us.

## Please retest

- **N-11:** 70 seconds away during a phone call, then return. The prompt should appear.
- **QA-14:** the three checks above.

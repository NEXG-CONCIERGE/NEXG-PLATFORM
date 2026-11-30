# NexG Rider: notes for App Store and Google Play review

> **For the owner, not for Apple or Google.** Paste the section "Review notes" into App Store Connect (App Review Information → Notes) and the Play Console (App content → App access → instructions). The login goes in the consoles' own sign-in fields, never in this file.
>
> Before submitting:
> 1. The migration `20270350000100_review_rider_demo_jobs` is on the live database.
> 2. You have run `bash scripts/review-rider.sh` and chosen the password. It makes the login `review.rider@nexgapp.com`.
> 3. The website answers: the app's Privacy link opens `https://www.nexgapp.com/legal/privacy`. (On 30 Nov 2026 every nexgapp.com page answered "402 DEPLOYMENT_DISABLED" from Vercel.)
> 4. You have done the run-through below yourself, on the build you are submitting.

---

## Review notes

NexG Rider is the app for NexG's delivery riders in Nairobi, Kenya. Riders apply and are approved on nexgapp.com/riders; the app is for approved riders only, so there is no sign-up inside it.

**Sign in.** On the first screen tap **Get started**, then sign in with the email and password given in this submission's sign-in fields. This review account only ever receives demo deliveries: no real customer, shop or money is involved.

**See a delivery from start to finish (about 3 minutes):**
1. Allow location while using the app when asked. It is used for directions and is only shared while you are delivering.
2. On the home screen tap **Go online**.
3. Within 15 seconds a delivery offer appears (from **Kijiji Grill House**, a demo shop). Tap **Accept delivery**.
4. Tap **I've arrived at pickup**, then **Confirm collection**.
5. Tap **I've arrived at drop-off**, then **Continue to handover**.
6. The demo customer has no handover code, so tap **Use photo proof instead**, choose who took it, take any photo, and tap **Submit proof**. The delivery shows as complete.

You don't need to be in Nairobi: the demo delivery works anywhere.

A new demo offer comes 30 seconds after each delivery, decline or timeout. Tap **Pause availability** to stop them. You can also try **Decline offer**, which ends that demo.

**Also in the app:** Earnings (no real pay for demo deliveries), Settings, Privacy, help and support screens, and Sign out.

**Account deletion.** Rider accounts are made on nexgapp.com, not in the app. To close one, a rider contacts NexG support from Settings → Ask support; NexG closes it after any cash or payouts are settled.

---

## What the reviewers check (for the owner)

| What they look at | Where NexG Rider stands |
|---|---|
| A working demo login that shows the app's main feature | PR #255 adds it. Live until the migration is pushed and the script is run: **not yet**. |
| The app doesn't crash and every button does something | Test on the build you submit (run-through below). |
| A privacy policy link that opens, in the app and in the store listing | **Broken while nexgapp.com is down** (Vercel 402). |
| Each permission explained and used only for its purpose (location, camera, photos, notifications) | Explained in app.config.ts. Location is foreground-only, so no background-location declaration is needed. |
| Account deletion if accounts are made in the app | Accounts are made on the website, so it isn't required. An in-app "Delete account" button is still safer. |
| No test or demo screens in the store build | "Preview all screens" only appears in development builds. |
| Store listing: screenshots, description, category, contact, support URL | Not prepared yet. |
| Google Play: Data safety form, content rating, target audience, App access instructions | Not filled yet; App access = the notes above. |
| Apple: App Privacy answers, export compliance (encryption), age rating | Not filled yet. |
| A production build | Only Android preview builds exist (26 Nov); no iOS build and no Play AAB yet. |

## Run it yourself

1. Do the four "Before submitting" steps at the top.
2. Install the build you will submit (for Android today: the preview build from Expo).
3. Follow "Review notes" exactly, as a reviewer would. Check each step's screen looks finished, especially Earnings: until a rider pay rate card is set in the console, it shows "not set".
4. Tap Privacy (Settings and the sign-in screen) and check the page opens.
5. Tap **Pause availability**, sign out, and sign in again.

If anything looks wrong, note the screen and the step and tell the Rider session.

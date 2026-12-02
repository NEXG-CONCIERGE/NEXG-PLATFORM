# NexG Rider: notes for App Store and Google Play review

> **For the owner, not for Apple or Google.** Paste the section "Review notes" into App Store Connect (App Review Information → Notes) and the Play Console (App content → App access → instructions). Logins and the password go in the consoles' own sign-in fields (Apple has one pair of fields: put the rider login there and the applicant and delete logins in the notes with the same password), never in this file.
>
> Before submitting:
> 1. The migrations `20270364000100_review_rider_demo_jobs` and `20270364000200_review_rider_scenarios` are on the live database (`20270359000100_host_rider_account_deletion`, for Delete account, is live since 30 Nov 2026).
> 2. You have run `bash scripts/review-rider.sh` and chosen the password. It makes `review.rider@nexg.test`, `review.applicant@nexg.test`, `delete.rider@nexg.test` and the hidden demo shop. Run it again after a review: it brings back the delete login if a reviewer deleted it.
> 3. The Nairobi rider rate card is on file: migration `20270365000200_nairobi_rider_rate_card` (PR #261, merged after this one) sets 180 base, 90 per km after 2 km, 20 per 5 minutes of waiting after 10, and 100 for a cancellation after pickup. Until it is live, every offer says "pay not set" and demo pay shows nothing.
> 4. The website answers: the app's Privacy link opens `https://www.nexgapp.com/legal/privacy`.
> 5. The build you submit has the Earnings change (demo pay shown) and Settings → Delete account, by a new build or an over-the-air update (both are in preview update `094f98ab`).
> 6. You have done the run-through below yourself, on the build you are submitting.

---

## Review notes

NexG Rider is the app for NexG's motorbike delivery riders in Nairobi, Kenya. A rider creates their account on nexgapp.com/riders, finishes their application in the app, and once NexG approves them, goes online to take deliveries.

These review accounts only ever get demo deliveries: no real customer, shop or money is involved. You don't need to be in Kenya: each demo is placed near where your device is.

**Sign in.** On the first screen tap **Get started**, then sign in with the rider email and password given in this submission.

**Take deliveries:**
1. Allow location while using the app. It is used for directions and is only shared while you are delivering.
2. On the home screen tap **Go online**.
3. A delivery offer appears straight away from **NexG Demo Kitchen**, about 600 m from you. Tap **Accept delivery**. (Or tap **Decline offer**: that demo ends and a new one comes a few seconds later.)
4. Ride to the pickup if you like, or tap **I've arrived at pickup** straight away.
5. Follow the screens to the end. The card's delivery note says what this delivery is about.

Each new offer shows a different situation that riders meet, in this order:

| Delivery | What happens | What you do |
|---|---|---|
| 1. Code at the door | The customer has a 4-digit code | At the door, enter the code printed on the delivery note |
| 2. Shop not ready | The shop is still preparing | Tap **Report a long wait**; the order is ready 2 minutes after you arrive, then collect it |
| 3. Pickup code | The shop checks your code | Show the pickup code on your screen; the shop enters it 30 seconds after you arrive and the order is collected |
| 4. Left with the askari | Nobody to hand it to | Tap **Use photo proof instead**, choose who took it, take any photo, **Submit proof** |
| 5. Can't deliver | The customer doesn't answer | Try contacting them, then **Can't deliver it?** with a photo; NexG approves it about a minute later |

A new offer comes a few seconds after each delivery ends. Tap **Pause availability** to stop them.

**Your account:** Earnings shows the pay for your demo deliveries. You can ask for an early payout to M-Pesa: the review account gets the answer a rider would, but nothing is sent or paid. Also try Notifications (a welcome message is waiting), Settings, Privacy, help and support, and Sign out. The phone number can't be changed on the review account.

**Applying to ride.** Sign out and sign in with the applicant email (same password). This account is part-way through applying: walk the profile, motorbike and document screens and submit. A submitted application waits for NexG's review, as a real one would; it starts again, documents and all, 30 minutes after the last submit or upload. The rider account's own documents are all on file and verified, as an approved rider's are.

**Account deletion.** Sign out and sign in with the delete email (same password). Open **Settings → Delete account**: it shows what is deleted and what NexG must keep, then **Delete my account** and **Yes, delete it for good** close it and return you to sign-in. That login then no longer works. A real rider is asked to finish any delivery, hand in cash, or wait for a payout first; this account has none. Please use this login for deletion, so the other two stay available.

---

## What the reviewers check (for the owner)

| What they look at | Where NexG Rider stands |
|---|---|
| A working demo login that shows every main feature | PR #255 adds the three logins and the five situations. **Not live** until the migrations are pushed and the script is run. |
| The app doesn't crash and every button does something | Test on the build you submit (run-through below). |
| A privacy policy link that opens, in the app and in the store listing | The website was back up on 30 Nov 2026 (it had been down with a Vercel 402). Check again before submitting. |
| Each permission explained and used only for its purpose (location, camera, photos, notifications) | Explained in app.config.ts. Location is foreground-only, so no background-location declaration is needed. |
| Account deletion, in the app | Settings → Delete account (preview update `094f98ab`, backend 20270359000100 live). Reviewers use `delete.rider@nexg.test`; re-run the script to bring it back. |
| No test or demo screens in the store build | "Preview all screens" only appears in development builds. |
| Store listing: screenshots, description, category, contact, support URL | Not prepared yet. |
| Google Play: Data safety form, content rating, target audience, App access instructions | Not filled yet; App access = the notes above. |
| Apple: App Privacy answers, export compliance (encryption), age rating | Not filled yet. |
| A production build | Only Android preview builds exist (26 Nov); no iOS build and no Play AAB yet. |

## Run it yourself

1. Do the "Before submitting" steps at the top.
2. Install the build you will submit (for Android today: the preview build from Expo, plus the over-the-air update for Earnings).
3. Follow "Review notes" exactly, as a reviewer would: all five deliveries, then the account screens, then the applicant, then Delete account with the delete login (and run the script again afterwards to bring it back).
4. Check each screen looks finished: the offer's pay, Earnings, the delivery note on each card.
5. Tap Privacy (Settings and the sign-in screen) and check the page opens.

If anything looks wrong, note the screen and the step and tell the Rider session.

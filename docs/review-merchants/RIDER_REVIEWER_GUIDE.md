# NexG Rider: notes for App Store and Google Play review

> **For the owner, not for Apple or Google.** Paste the section "Review notes" into App Store Connect (App Review Information → Notes) and the Play Console (App content → App access → instructions). Logins and the password go in the consoles' own sign-in fields (Apple has one pair of fields: put the rider login there and the applicant login in the notes with the same password), never in this file.
>
> Before submitting:
> 1. The migrations `20270350000100_review_rider_demo_jobs` and `20270350000200_review_rider_scenarios` are on the live database.
> 2. You have run `bash scripts/review-rider.sh` and chosen the password. It makes `review.rider@nexgapp.com`, `review.applicant@nexgapp.com` and the hidden demo shop.
> 3. A rider pay rate card is set for Nairobi in the console, so the demos pay and Earnings fill in. Without one, every offer says "pay not set".
> 4. The website answers: the app's Privacy link opens `https://www.nexgapp.com/legal/privacy`.
> 5. The build you submit has the Earnings change (Rider app `nexg-backend.ts`, demo pay shown), by a new build or an over-the-air update.
> 6. You have done the run-through below yourself, on the build you are submitting.

---

## Review notes

NexG Rider is the app for NexG's motorbike delivery riders in Nairobi, Kenya. A rider creates their account on nexgapp.com/riders, finishes their application in the app, and once NexG approves them, goes online to take deliveries.

These review accounts only ever get demo deliveries: no real customer, shop or money is involved. You don't need to be in Kenya: each demo is placed near where your device is.

**Sign in.** On the first screen tap **Get started**, then sign in with the rider email and password given in this submission.

**Take deliveries:**
1. Allow location while using the app. It is used for directions and is only shared while you are delivering.
2. On the home screen tap **Go online**.
3. Within 15 seconds a delivery offer appears from **NexG Demo Kitchen**, about 600 m from you. Tap **Accept delivery**. (Or tap **Decline offer**: that demo ends and a new one comes 30 seconds later.)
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

A new offer comes 30 seconds after each delivery ends. Tap **Pause availability** to stop them.

**Your account:** Earnings shows the pay for your demo deliveries. You can ask for an early payout to M-Pesa: the review account gets the answer a rider would, but nothing is sent or paid. Also try Notifications (a welcome message is waiting), Settings, Privacy, help and support, and Sign out. The phone number can't be changed on the review account.

**Applying to ride.** Sign out and sign in with the applicant email (same password). This account is part-way through applying: walk the profile, motorbike and document screens and submit. A submitted application waits for NexG's review, as a real one would; it starts again 30 minutes later.

**Account deletion.** Rider accounts are made on nexgapp.com, not in the app. To close one, a rider contacts NexG support from Settings → Ask support; NexG closes it after any cash or payouts are settled.

---

## What the reviewers check (for the owner)

| What they look at | Where NexG Rider stands |
|---|---|
| A working demo login that shows every main feature | PR #255 adds both logins and the five situations. **Not live** until the migrations are pushed and the script is run. |
| The app doesn't crash and every button does something | Test on the build you submit (run-through below). |
| A privacy policy link that opens, in the app and in the store listing | The website was back up on 30 Nov 2026 (it had been down with a Vercel 402). Check again before submitting. |
| Each permission explained and used only for its purpose (location, camera, photos, notifications) | Explained in app.config.ts. Location is foreground-only, so no background-location declaration is needed. |
| Account deletion if accounts are made in the app | Accounts are made on the website, so it isn't required. An in-app "Delete account" button is still safer. |
| No test or demo screens in the store build | "Preview all screens" only appears in development builds. |
| Store listing: screenshots, description, category, contact, support URL | Not prepared yet. |
| Google Play: Data safety form, content rating, target audience, App access instructions | Not filled yet; App access = the notes above. |
| Apple: App Privacy answers, export compliance (encryption), age rating | Not filled yet. |
| A production build | Only Android preview builds exist (26 Nov); no iOS build and no Play AAB yet. |

## Run it yourself

1. Do the "Before submitting" steps at the top.
2. Install the build you will submit (for Android today: the preview build from Expo, plus the over-the-air update for Earnings).
3. Follow "Review notes" exactly, as a reviewer would: all five deliveries, then the account screens, then the applicant.
4. Check each screen looks finished: the offer's pay, Earnings, the delivery note on each card.
5. Tap Privacy (Settings and the sign-in screen) and check the page opens.

If anything looks wrong, note the screen and the step and tell the Rider session.

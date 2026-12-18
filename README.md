# Garage manuals

A phone-first workshop app for motorcycle manuals:

- **Torque search:** every torque setting, with Nm, lbf ft, thread size and thread-locker notes.
- **Specs:** the manual's specification pages, laid out to read on a phone.
- **Ask:** questions answered by Claude from the manual pages, with links to each page it used.
- **Add bike:** upload a manual PDF, or import a ready-made bike file.
- **Offline:** installable on your home screen. Bikes you've opened keep working without signal.

Only accounts you approve can get in.

**How it's built:**

- **GitHub Pages** hosts the app files. The repo holds **no manual data**, so it's safe for it to be public.
- **Supabase** handles logins, approvals and private storage for manuals and torque tables. It also runs one small server function that calls Claude with your Anthropic key.

```
index.html, app.js, sw.js …           the app (GitHub Pages)
config.js                             your Supabase address and public key
supabase/migrations/001_garage.sql    database, access rules, storage
supabase/functions/ask/index.ts       the Ask server function
```

---

## Setup (about 20 minutes, works from a phone browser)

### 1. Create the Supabase project
1. Sign up at **supabase.com** and create a new project. The free plan is fine; London is the closest region for the UK.
2. Wait for it to finish setting up.

### 2. Create the database and access rules
1. In Supabase, open **SQL Editor → New query**.
2. Paste in the whole of `supabase/migrations/001_garage.sql`.
3. **On line 6, replace `you@example.com` with the email you'll sign up with.** That account automatically becomes the admin.
4. Press **Run**. You should see "Success".

### 3. Set up sign-in
1. Go to **Authentication → Sign In / Providers → Email**. Make sure Email is on and **Confirm email** is on.
2. Go to **Authentication → URL Configuration**:
   - **Site URL:** your GitHub Pages address, e.g. `https://YOUR-USERNAME.github.io/garage-manuals/`
   - **Redirect URLs:** add the same address.
3. Optional: under **Authentication → Policies** (or **Sign In / Providers**), set a minimum password length of 8.

### 4. Add the Ask server function
1. Get an API key at **console.anthropic.com → API Keys**. Set a monthly spend limit under **Billing** while you're there.
2. In Supabase, go to **Edge Functions → Secrets** and add:
   - `ANTHROPIC_API_KEY`: your key. **Only ever paste it here**, never into the app or GitHub.
   - Optional `DAILY_LIMIT`: questions per person per day. Default is 150.
   - Optional `ALLOWED_ORIGIN`: e.g. `https://YOUR-USERNAME.github.io`. This stops other websites calling your function.
   - Optional `ANTHROPIC_MODEL`: default `claude-sonnet-5-5`.
3. Go to **Edge Functions → Deploy a new function → Via Editor**.
4. Name the function exactly `ask` and paste in `supabase/functions/ask/index.ts`.
5. Leave **Verify JWT** switched on, then press **Deploy**.

### 5. Point the app at your Supabase project
1. In Supabase, go to **Project Settings → API Keys**. Copy the **Project URL** and the **anon / publishable** key. Both are designed to be public; never use the `service_role` or secret key here.
2. In GitHub, edit `config.js` and paste the two values in. Commit the change.

### 6. Turn on GitHub Pages
1. In the repo, go to **Settings → Pages**.
2. Set **Source: Deploy from a branch** and **Branch: main / (root)**, then save.
3. After a minute, the address appears at the top of that page. It must match the Site URL from step 3.

### 7. First sign-in and your bikes
1. Open the site and choose **Create account**, using the admin email from step 2.
2. Confirm your email from the link Supabase sends, then sign in.
3. Open **≡ → Add or manage bikes → Import bike file**. Pick `Triumph-TF-250-E.bike.json` and keep **Share with everyone approved** ticked.
4. Do the same for `KTM-2020-TPI.bike.json`.
5. To install the app, open **≡ → Install on this phone**.

---

## Using it

### Approving people
1. Send them the link. They choose **Create account**, confirm their email, then see "Waiting for approval".
2. Open **≡ → Approve people** and approve them. A yellow dot on the ≡ button means someone is waiting.
3. **Remove access** takes them out again at any time.

### Who sees what

| | You (admin) | Approved people | Waiting / not signed in |
|---|---|---|---|
| Shared bikes | see, add, remove | see | nothing |
| Their own added bikes | — | see, add, remove (only they see them) | nothing |
| Ask | yes | yes (daily limit) | no |

Supabase's database rules enforce all of this, not just the app's screens.

### Adding a bike from a PDF
1. Open **≡ → Add or manage bikes → From a manual PDF**.
2. The phone reads the PDF, then Claude pulls out the torque table.
3. PDFs under 50 MB are also stored, so the **PDF** link in the page viewer opens the real page with its diagrams.
4. Scanned manuals (photos of pages) can't be read.

### Costs
- **Supabase free plan:** 500 MB database, 1 GB storage and 50,000 users. Free projects pause after a week with no visits; reopen it from the Supabase dashboard if that happens. The Pro plan (about $25/month) never pauses.
- **Anthropic:** pay per use. An Ask question costs roughly a penny or two. Reading a new manual's torque table costs roughly 10–30p.

### Updating the app
Edit files in GitHub and commit. Also bump `VERSION` in `sw.js` (e.g. `garage-v2`) so installed phones pick up the change.

### If something goes wrong
- **"Not set up yet"**: `config.js` still has the placeholder values.
- **Sign-in link opens the wrong page**: the Site URL in step 3 doesn't match the Pages address.
- **Ask says it isn't set up**: the `ANTHROPIC_API_KEY` secret is missing, or the function isn't named `ask`.
- **Ask fails for everyone**: check **Edge Functions → ask → Logs** in Supabase.

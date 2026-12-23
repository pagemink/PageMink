# PageMink web app

Converts books inside the browser, using the same Rust code as the command line compiled to WebAssembly. Conversion does not upload books. No account is needed.

The site is static files with no dependencies or bundler. It needs no server of its own.

## Build and run

```sh
rustup target add wasm32-wasip1
sh web/build.sh
python3 -m http.server 8000 --directory web/public
```

Open <http://localhost:8000>. Run `sh web/build.sh` again after changing the Rust code.

## Test

Build the command line first, because the tests compare its output with the browser's:

```sh
cargo build --release --locked
PAGEMINK_TEST_CLI="$PWD/target/release/pagemink" node --test web/test/index.js
```

With Python Playwright 1.58 and its WebKit and Chromium browsers installed, run `python3 web/test/mobile.py` after building. It serves the local release on loopback. Set `PAGEMINK_TEST_URL=https://pagemink.com` to check the live site instead. The mobile profiles simulate touch and screen size. Repeat on real iOS Safari and Android Chrome before release.

## Publish

Build, then upload `web/public/` to any static host over HTTPS. Two settings matter:

- Serve `pagemink.wasm` as `application/wasm`.
- Compress it. It is about 8.7 MB, or 2.1 MB with Brotli.

`web/public/pagemink.wasm` is not in Git, so build it before each upload.

## Optional sign-in

Without this setup the app shows no sign-in. With it, people can sign in by email code to sync their saved library. Converting still needs no account, and books are converted in the browser either way.

You need a [Supabase](https://supabase.com) project, the Supabase CLI, and a [Resend](https://resend.com) account with a verified domain to send the emails from.

1. **Database.** In the project's SQL editor, run [`supabase/schema.sql`](supabase/schema.sql) and then [`supabase/abuse.sql`](supabase/abuse.sql). Both can be run again after an update.
2. **Functions.** Set the address of the site, then deploy. `SEND_EMAIL_HOOK_SECRET` comes from step 3, so set it when you have it.

   ```sh
   cd web
   supabase link --project-ref your-project
   supabase secrets set SITE_URL=https://your-site.example MAIL_FROM="PageMink <code@your-domain.example>" RESEND_API_KEY=your-key
   supabase functions deploy gate send-email account
   ```

3. **Auth hooks.** Under Authentication, turn on two hooks. Without them people can go around the limits.
   - *Before User Created*: the Postgres function `public.gate_before_user_created`.
   - *Send Email*: the HTTPS address `https://your-project.supabase.co/functions/v1/send-email`. Generate its secret and run `supabase secrets set SEND_EMAIL_HOOK_SECRET="v1,whsec_..."`.
4. **Auth settings.** Set the email code to 8 digits and 10 minutes. Turn off every sign-in method except email, and turn off anonymous sign-ins. Under Rate Limits, turn on IP address forwarding and raise the hourly email limit to suit your mail plan.
5. **Site.** Save the project address and its publishable key, then publish the site. Never use a secret key here:

   ```sh
   node web/configure.mjs https://your-project.supabase.co sb_publishable_your_key
   ```

   This writes `public/config.js` and allows that address in the page's security policy.
6. **Check it.** Sign in on the site once. Then ask for a code without the site. This must fail, and no email may arrive:

   ```sh
   curl -i https://your-project.supabase.co/auth/v1/otp -H "apikey: sb_publishable_your_key" -H "Content-Type: application/json" -d '{"email":"your-own-address@example.com"}'
   ```

   If the site itself always answers "Try again in 1 min", look at the log of the `gate` function. It lets nobody in when the visitor's address is missing. `CLIENT_IP_HEADER` sets which header to read; never choose one that visitors can set themselves.

### How abuse is limited

The limits run in the database, so changing the page does not avoid them.

- **A price for each code.** The browser solves a small puzzle before an email is sent. Normal visitors wait well under a second. The puzzle gets up to 256 times harder as a sign-in looks more suspicious, and above a set score it is refused for an hour.
- **A score.** It counts the different mailboxes that asked for a code and never used it, for the device, the browser's fingerprint, the address, the network, and the email domain. Old requests fade. Finished sign-ins count in favour, so a school that shares one address is not punished.
- **Hard limits** for each mailbox, device, address, and network, by the hour and by the day. `a+1@` and `a+2@` count as one mailbox.
- **A daily total** that stays below the mail plan's own limit. The default quota allows up to 95 requests per UTC day, including at most 65 from unfamiliar device and email pairs. The remaining capacity is reserved for returning pairs. Aliases share throttles but do not share sign-in credit. During the upgrade, existing users must sign in once to qualify for the reserve.
- **The library** has limits for each person and for the whole site, measured from the stored files.

A fingerprint can be faked, so it only adds to the score and never blocks anyone by itself. Fingerprints, device ids, addresses, and emails are stored here only as keyed hashes and are deleted after 30 days. Some countries ask for a privacy notice or consent before fingerprinting; check the rules where you publish.

Someone with enough addresses can still use up the emails meant for new people on a given day. The one-minute mailbox cooldown and the total daily limit still apply to returning users. The converter works independently.

Change the limits in SQL. In `abuse.limits`, `burst` is the number allowed at once, and it refills over `period`. Keep `known_emails` below `daily_emails`. Set `daily_emails` a little below your mail plan's daily limit; the default suits Resend's free 100 a day, counted from midnight UTC:

```sql
update abuse.settings set daily_emails = 1500, known_emails = 300;
update abuse.limits set burst = 30 where kind = 'address';
update public.library_limits set max_bytes = 500000000, total_bytes = 50000000000;
```

Books over 50 MB stay in the browser.

### Test the server side

```sh
sh web/test/database.sh                                  # needs Postgres 15 or newer
deno test --allow-env web/supabase/functions/
```

## Limits

- Markdown files cannot load pictures from other files on the computer. Use the command line for those.
- The browser and the device's memory limit the size of a book.

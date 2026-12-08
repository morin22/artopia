# Artopia

A responsive bilingual English/Arabic Artopia website with one Christmas Workshops experience, three canvas designs, live slot availability, InstaPay screenshot submission, and an authenticated owner dashboard.

## Local preview

Open `index.html` or serve the folder with `python3 -m http.server 8000`. With blank Supabase settings the booking form works in preview mode only: no real booking is confirmed, and no screenshot is sent to Artopia.

## Configure live bookings

1. Create a Supabase project and run [`supabase.sql`](supabase.sql) in the SQL editor. It creates the day/slot schedule, booking tables, capacity guards, RLS policies, and a private screenshot bucket.
2. Create the owner login in Supabase Authentication using an email and password. Copy the user UUID and grant dashboard access with the final SQL statement in `supabase.sql`. Keep these credentials private; they are never written into the site.
3. In `index.html`, set `window.ARTOPIA_CONFIG.supabaseUrl`, `supabaseAnonKey`, and the official `instapayHandle`. Only use the project's public anon/publishable key in the website. Never expose a service-role key.
4. In Supabase Auth settings, allow the deployed Netlify URL.
5. Sign in through Owner Access, set the exact Thursday/Friday/Saturday dates, and adjust each slot's customer capacity. Default slots are Thursday 7–9 PM; Friday and Saturday 12–2 PM, 4–6 PM, 7–9 PM, and 9–11 PM.

Each design is priced at 680 EGP after a 20% discount from 850 EGP. The checkout collects a 340 EGP deposit screenshot and records a 340 EGP workshop-day balance. A submitted screenshot immediately confirms the booking, as requested. The database stores screenshots in a private bucket and only an authenticated owner can view them. The public booking form cannot read customer records. Slot capacity is enforced server-side to prevent overbooking.

The site deploys as static files from the repository root; `netlify.toml` sets that publish directory.

# Artopia

A responsive bilingual (English / Arabic) workshop website with an independent booking flow for each workshop, WhatsApp handoff, and a private Supabase owner dashboard.

## Preview

Open `index.html` in a browser or serve this directory with any static web server. With the blank configuration in place, the UI runs in **local preview mode**: booking requests live only in that browser's local storage. It is not suitable for accepting public bookings.

## Enable live bookings and the owner dashboard

1. Create a Supabase project and run [`supabase.sql`](supabase.sql) in its SQL editor.
2. Create the owner login under Supabase Authentication. Copy that user's UUID and insert it into `public.admin_users` using the final SQL comment in `supabase.sql`.
3. In `index.html`, fill in `window.ARTOPIA_CONFIG` with the Supabase project URL, the **publishable/anon key**, official WhatsApp number in international digits (without `+`), and the Instapay handle supplied by the owner.
4. In Supabase Auth settings, add the deployed website URL to the allowed site URLs. Keep email/password sign-in enabled and do not expose a service-role key.
5. Add workshop dates and update seat counts in the owner dashboard. Set customer-facing images by entering their public image URL in the workshop editor. The venue hero and workshop cover images are included in `assets/`.

The database validates booking totals and capacity on the server. Pending and confirmed requests reserve capacity; rejected requests release it. Visitors can create a pending booking, but cannot read booking records or set payment state. Only an authenticated account granted the `admin_users` role can access customer records and change booking/payment statuses. Revenue totals include payment-received and confirmed payments only.

## Notes

- Booking details are saved to Supabase before WhatsApp opens.
- Instapay instructions show the configured handle; payment is never automatically marked as received.
- Payment screenshot upload is not configured. Add a private Supabase Storage bucket and an authenticated review flow before enabling it.
- Owner dashboard actions require the Supabase setup above. No owner password or payment/phone detail is hardcoded in this project.

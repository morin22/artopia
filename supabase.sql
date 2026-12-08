-- Run in the Supabase SQL editor. Never put the service_role key in the website.
create extension if not exists pgcrypto;

create table if not exists public.admin_users (
  user_id uuid primary key references auth.users(id) on delete cascade
);
alter table public.admin_users enable row level security;
grant select on public.admin_users to authenticated;
drop policy if exists "Admins can read their own role" on public.admin_users;
create policy "Admins can read their own role" on public.admin_users for select to authenticated using (user_id = auth.uid());

create or replace function public.is_artopia_admin()
returns boolean language sql stable security definer set search_path = public
as $$ select exists(select 1 from public.admin_users where user_id = auth.uid()) $$;
revoke all on function public.is_artopia_admin() from public;
grant execute on function public.is_artopia_admin() to anon, authenticated;

create table if not exists public.workshops (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  description text not null default '',
  price integer not null default 850 check (price >= 0),
  date_time text not null default 'Date to be announced',
  seats integer not null default 12 check (seats >= 0),
  photo_url text,
  location text not null default 'Maran Residence, Cairo',
  active boolean not null default true,
  created_at timestamptz not null default now()
);
alter table public.workshops enable row level security;
grant select on public.workshops to anon, authenticated;
grant insert, update, delete on public.workshops to authenticated;
drop policy if exists "Anyone can view active workshops" on public.workshops;
create policy "Anyone can view active workshops" on public.workshops for select to anon, authenticated using (active or public.is_artopia_admin());
drop policy if exists "Admins manage workshops" on public.workshops;
create policy "Admins manage workshops" on public.workshops for all to authenticated using (public.is_artopia_admin()) with check (public.is_artopia_admin());

create table if not exists public.bookings (
  id uuid primary key default gen_random_uuid(),
  workshop_id uuid not null references public.workshops(id),
  workshop_name text not null,
  customer_name text not null check (length(customer_name) between 1 and 100),
  phone text not null check (length(phone) between 3 and 25),
  email text,
  participants integer not null check (participants between 1 and 12),
  total_amount integer not null check (total_amount >= 0),
  booking_status text not null default 'pending_confirmation' check (booking_status in ('pending_confirmation','confirmed','rejected')),
  payment_status text not null default 'pending_payment' check (payment_status in ('pending_payment','payment_received','confirmed')),
  payment_screenshot_url text,
  created_at timestamptz not null default now()
);
create index if not exists bookings_workshop_status_idx on public.bookings(workshop_id, booking_status);
alter table public.bookings enable row level security;
grant insert on public.bookings to anon, authenticated;
grant select, update on public.bookings to authenticated;
drop policy if exists "Visitors can submit booking requests" on public.bookings;
create policy "Visitors can submit booking requests" on public.bookings for insert to anon, authenticated with check (
  booking_status = 'pending_confirmation' and payment_status = 'pending_payment'
);
drop policy if exists "Admins can read bookings" on public.bookings;
create policy "Admins can read bookings" on public.bookings for select to authenticated using (public.is_artopia_admin());
drop policy if exists "Admins can update bookings" on public.bookings;
create policy "Admins can update bookings" on public.bookings for update to authenticated using (public.is_artopia_admin()) with check (public.is_artopia_admin());

-- Server-side capacity guard: all non-rejected requests hold their seats.
create or replace function public.guard_booking_capacity()
returns trigger language plpgsql security definer set search_path = public
as $$
declare capacity integer; reserved integer;
begin
  select seats into capacity from public.workshops where id = new.workshop_id and active = true for update;
  if capacity is null then raise exception 'This workshop is not available'; end if;
  if tg_op = 'INSERT' or (old.workshop_id is distinct from new.workshop_id or old.participants is distinct from new.participants or old.booking_status = 'rejected' and new.booking_status <> 'rejected') then
    select coalesce(sum(participants),0) into reserved from public.bookings where workshop_id = new.workshop_id and booking_status <> 'rejected' and (tg_op = 'INSERT' or id <> new.id);
    if reserved + new.participants > capacity then raise exception 'Not enough seats remain'; end if;
  end if;
  return new;
end $$;
drop trigger if exists booking_capacity_guard on public.bookings;
create trigger booking_capacity_guard before insert or update on public.bookings for each row execute function public.guard_booking_capacity();

create or replace function public.public_workshop_availability()
returns table(workshop_id uuid, seats_remaining integer)
language sql stable security definer set search_path = public
as $$
  select w.id, greatest(0, w.seats - coalesce(sum(b.participants) filter (where b.booking_status <> 'rejected'),0))::integer
  from public.workshops w left join public.bookings b on b.workshop_id = w.id
  where w.active group by w.id, w.seats
$$;
grant execute on function public.public_workshop_availability() to anon, authenticated;

-- Recalculate prices on the server; client-submitted totals are never trusted.
create or replace function public.set_booking_total()
returns trigger language plpgsql security definer set search_path = public
as $$ declare unit_price integer; title text;
begin
  select price,name into unit_price,title from public.workshops where id = new.workshop_id and active = true;
  if unit_price is null then raise exception 'This workshop is not available'; end if;
  new.workshop_name := title;
  new.total_amount := unit_price * new.participants;
  return new;
end $$;
drop trigger if exists booking_total on public.bookings;
create trigger booking_total before insert on public.bookings for each row execute function public.set_booking_total();

insert into public.workshops (name,description,price,date_time,seats,active)
select 'Christmas Tree Sculpting','Create your own elegant Christmas tree using sculpting techniques. Enjoy a relaxing artistic experience and take home your handmade Christmas decoration.',850,'Date to be announced',12,true
where not exists (select 1 from public.workshops where name='Christmas Tree Sculpting');
insert into public.workshops (name,description,price,date_time,seats,active)
select 'Christmas Tree Candle Art','Bring the Christmas spirit to life through a beautiful artistic canvas experience. Create your own festive masterpiece and enjoy a cozy creative atmosphere.',850,'Date to be announced',12,true
where not exists (select 1 from public.workshops where name='Christmas Tree Candle Art');

-- After creating the owner account in Supabase Authentication, grant dashboard access:
-- insert into public.admin_users(user_id) values ('OWNER_AUTH_USER_UUID');

-- Christmas Workshops: three canvas designs, day/time capacity, screenshot uploads.
create table if not exists public.christmas_event_days (
  day_code text primary key check (day_code in ('thu','fri','sat')),
  day_name text not null,
  event_date date,
  active boolean not null default true
);

create table if not exists public.christmas_slots (
  id text primary key,
  day_code text not null references public.christmas_event_days(day_code),
  start_time time not null,
  end_time time not null,
  capacity integer not null default 12 check (capacity >= 0),
  active boolean not null default true,
  check (end_time > start_time)
);

create table if not exists public.christmas_bookings (
  id uuid primary key default gen_random_uuid(),
  customer_name text not null check (length(customer_name) between 1 and 100),
  phone text not null check (length(phone) between 3 and 25),
  product_id text not null check (product_id in ('tree','snowman','lantern-tree')),
  slot_id text not null references public.christmas_slots(id),
  total_amount integer not null default 680 check (total_amount = 680),
  deposit_amount integer not null default 340 check (deposit_amount = 340),
  balance_amount integer not null default 340 check (balance_amount = 340),
  booking_status text not null default 'confirmed' check (booking_status in ('confirmed','cancelled')),
  payment_status text not null default 'confirmed' check (payment_status in ('confirmed','cancelled')),
  screenshot_path text not null,
  created_at timestamptz not null default now(),
  payment_confirmed_at timestamptz not null default now()
);

alter table public.christmas_event_days enable row level security;
alter table public.christmas_slots enable row level security;
alter table public.christmas_bookings enable row level security;
grant select on public.christmas_event_days, public.christmas_slots to anon, authenticated;
grant insert on public.christmas_bookings to anon, authenticated;
grant select, update on public.christmas_bookings to authenticated;
grant update on public.christmas_event_days, public.christmas_slots to authenticated;

drop policy if exists "Public can view active Christmas days" on public.christmas_event_days;
create policy "Public can view active Christmas days" on public.christmas_event_days for select to anon, authenticated using (active or public.is_artopia_admin());
drop policy if exists "Public can view active Christmas slots" on public.christmas_slots;
create policy "Public can view active Christmas slots" on public.christmas_slots for select to anon, authenticated using (active or public.is_artopia_admin());
drop policy if exists "Admins manage Christmas days" on public.christmas_event_days;
create policy "Admins manage Christmas days" on public.christmas_event_days for update to authenticated using (public.is_artopia_admin()) with check (public.is_artopia_admin());
drop policy if exists "Admins manage Christmas slots" on public.christmas_slots;
create policy "Admins manage Christmas slots" on public.christmas_slots for update to authenticated using (public.is_artopia_admin()) with check (public.is_artopia_admin());
drop policy if exists "Customers submit confirmed Christmas bookings" on public.christmas_bookings;
create policy "Customers submit confirmed Christmas bookings" on public.christmas_bookings for insert to anon, authenticated with check (booking_status = 'confirmed' and payment_status = 'confirmed');
drop policy if exists "Admins read Christmas bookings" on public.christmas_bookings;
create policy "Admins read Christmas bookings" on public.christmas_bookings for select to authenticated using (public.is_artopia_admin());
drop policy if exists "Admins update Christmas bookings" on public.christmas_bookings;
create policy "Admins update Christmas bookings" on public.christmas_bookings for update to authenticated using (public.is_artopia_admin()) with check (public.is_artopia_admin());

insert into public.christmas_event_days(day_code,day_name) values
  ('thu','Thursday'),('fri','Friday'),('sat','Saturday')
on conflict (day_code) do nothing;
insert into public.christmas_slots(id,day_code,start_time,end_time) values
  ('thu-19','thu','19:00','21:00'),
  ('fri-12','fri','12:00','14:00'),('fri-16','fri','16:00','18:00'),('fri-19','fri','19:00','21:00'),('fri-21','fri','21:00','23:00'),
  ('sat-12','sat','12:00','14:00'),('sat-16','sat','16:00','18:00'),('sat-19','sat','19:00','21:00'),('sat-21','sat','21:00','23:00')
on conflict (id) do nothing;

create or replace function public.public_workshop_slot_availability()
returns table(slot_id text,day_code text,day_name text,event_date date,start_time text,end_time text,capacity integer,booked_count bigint,seats_remaining integer,active boolean)
language sql stable security definer set search_path = public
as $$
  select s.id,d.day_code,d.day_name,d.event_date,to_char(s.start_time,'HH24:MI'),to_char(s.end_time,'HH24:MI'),s.capacity,
    count(b.id) filter (where b.booking_status='confirmed'),
    greatest(0,s.capacity-(count(b.id) filter (where b.booking_status='confirmed'))::integer),s.active and d.active
  from public.christmas_slots s join public.christmas_event_days d on d.day_code=s.day_code
  left join public.christmas_bookings b on b.slot_id=s.id
  where s.active and d.active
  group by s.id,d.day_code,d.day_name,d.event_date,s.start_time,s.end_time,s.capacity,s.active,d.active
  order by case d.day_code when 'thu' then 1 when 'fri' then 2 else 3 end,s.start_time
$$;
grant execute on function public.public_workshop_slot_availability() to anon, authenticated;

create or replace function public.confirm_christmas_booking()
returns trigger language plpgsql security definer set search_path = public
as $$
declare slot_capacity integer; slot_active boolean; day_active boolean; current_bookings integer;
begin
  select s.capacity,s.active,d.active into slot_capacity,slot_active,day_active
    from public.christmas_slots s join public.christmas_event_days d on d.day_code=s.day_code
    where s.id=new.slot_id for update of s;
  if slot_capacity is null or not slot_active or not day_active then raise exception 'This time slot is unavailable'; end if;
  if not exists(select 1 from storage.objects where bucket_id='artopia-payment-screenshots' and name=new.screenshot_path) then raise exception 'Upload your InstaPay screenshot first'; end if;
  select count(*) into current_bookings from public.christmas_bookings where slot_id=new.slot_id and booking_status='confirmed';
  if current_bookings >= slot_capacity then raise exception 'No spots remain in this time slot'; end if;
  new.total_amount:=680; new.deposit_amount:=340; new.balance_amount:=340;
  new.booking_status:='confirmed'; new.payment_status:='confirmed'; new.payment_confirmed_at:=now();
  return new;
end $$;
drop trigger if exists christmas_booking_confirmation on public.christmas_bookings;
create trigger christmas_booking_confirmation before insert on public.christmas_bookings for each row execute function public.confirm_christmas_booking();

create or replace function public.guard_christmas_slot_capacity()
returns trigger language plpgsql security definer set search_path = public
as $$ declare booked integer;
begin
  select count(*) into booked from public.christmas_bookings where slot_id=new.id and booking_status='confirmed';
  if new.capacity < booked then raise exception 'Capacity cannot be lower than the number of confirmed customers'; end if;
  return new;
end $$;
drop trigger if exists christmas_capacity_check on public.christmas_slots;
create trigger christmas_capacity_check before update of capacity on public.christmas_slots for each row execute function public.guard_christmas_slot_capacity();

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values ('artopia-payment-screenshots','artopia-payment-screenshots',false,5242880,array['image/jpeg','image/png','image/webp'])
on conflict (id) do update set public=false,file_size_limit=5242880,allowed_mime_types=array['image/jpeg','image/png','image/webp'];
drop policy if exists "Customers upload InstaPay screenshots" on storage.objects;
create policy "Customers upload InstaPay screenshots" on storage.objects for insert to anon,authenticated with check (bucket_id='artopia-payment-screenshots');
drop policy if exists "Admins view InstaPay screenshots" on storage.objects;
create policy "Admins view InstaPay screenshots" on storage.objects for select to authenticated using (bucket_id='artopia-payment-screenshots' and public.is_artopia_admin());

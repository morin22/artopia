-- Run in the Supabase SQL editor. Never put the service_role key in the website.
create extension if not exists pgcrypto;

create table if not exists public.admin_users (
  user_id uuid primary key references auth.users(id) on delete cascade
);
alter table public.admin_users enable row level security;
grant select on public.admin_users to authenticated;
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
create policy "Anyone can view active workshops" on public.workshops for select to anon, authenticated using (active or public.is_artopia_admin());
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
create policy "Visitors can submit booking requests" on public.bookings for insert to anon, authenticated with check (
  booking_status = 'pending_confirmation' and payment_status = 'pending_payment'
);
create policy "Admins can read bookings" on public.bookings for select to authenticated using (public.is_artopia_admin());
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

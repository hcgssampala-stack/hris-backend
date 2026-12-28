-- =============================================================================
-- Migrasi: Org Chart module (feature/org-chart)
--
-- Menambah dukungan untuk:
--   1. Garis putus (dotted line) per slot jabatan, mis. HCGS Manager -> Country HR Manager.
--   2. Atasan ganda (kotak bersama / shared box) lewat position_slot_extra_parents.
--   3. Pencegahan siklus pada parent_slot_id dan dotted_parent_slot_id.
--   4. Permission org.chart.read / org.chart.edit / org.position.edit.
--
-- Aman dijalankan berulang kali (idempoten): kolom dicek dulu sebelum ditambahkan, tabel pakai
-- IF NOT EXISTS, fungsi pakai OR REPLACE, trigger dan policy di-drop dulu sebelum dibuat ulang,
-- insert permission/role_permission pakai ON CONFLICT DO NOTHING atau WHERE NOT EXISTS.
--
-- PRASYARAT yang harus sudah ada di database target sebelum migrasi ini dijalankan:
--   - Tabel: position_slots, positions, permissions, roles, role_permissions
--   - Schema audit dengan fungsi audit.log_change()
-- Jalankan dulu: SELECT to_regclass('public.position_slots'); -- harus tidak NULL
--
-- ROLLBACK: lihat blok di akhir file (dikomentari). Jalankan manual, baris per baris, setelah
-- memastikan tidak ada baris data yang bergantung pada kolom/tabel yang akan dihapus.
--
-- Cara pakai:
--   psql "$DATABASE_URL" -f 03_org_chart.sql
-- =============================================================================

-- 1. Kolom garis putus -------------------------------------------------------------------------

do $$
begin
  if not exists (
    select 1 from information_schema.columns
    where table_schema = 'public'
      and table_name = 'position_slots'
      and column_name = 'dotted_parent_slot_id'
  ) then
    alter table public.position_slots
      add column dotted_parent_slot_id uuid null
        references public.position_slots (id) on delete set null;
  end if;
end $$;

create index if not exists position_slots_dotted_parent_idx
  on public.position_slots (dotted_parent_slot_id);

-- 2. Atasan ganda (kotak bersama) --------------------------------------------------------------

create table if not exists public.position_slot_extra_parents (
  slot_id        uuid not null references public.position_slots (id) on delete cascade,
  parent_slot_id uuid not null references public.position_slots (id) on delete cascade,
  created_at     timestamptz not null default now(),
  primary key (slot_id, parent_slot_id)
);

create index if not exists position_slot_extra_parents_parent_idx
  on public.position_slot_extra_parents (parent_slot_id);

alter table public.position_slot_extra_parents enable row level security;

drop policy if exists position_slot_extra_parents_select on public.position_slot_extra_parents;
create policy position_slot_extra_parents_select
  on public.position_slot_extra_parents
  for select
  using (
    exists (
      select 1 from public.position_slots ps
      where ps.id = position_slot_extra_parents.slot_id
        and ps.company_id = current_company_id()
    )
  );

drop policy if exists position_slot_extra_parents_write on public.position_slot_extra_parents;
create policy position_slot_extra_parents_write
  on public.position_slot_extra_parents
  for all
  using (has_permission('org.chart.edit'))
  with check (has_permission('org.chart.edit'));

-- 3. Cegah siklus pada parent_slot_id dan dotted_parent_slot_id --------------------------------
-- Sebuah slot tidak boleh menjadi atasan (langsung atau lewat rantai) dari dirinya sendiri.

create or replace function public.org_chart_prevent_cycle()
returns trigger
language plpgsql
as $$
declare
  current_id uuid;
  depth int := 0;
begin
  if new.parent_slot_id is not null then
    current_id := new.parent_slot_id;
    while current_id is not null and depth < 1000 loop
      if current_id = new.id then
        raise exception 'org_chart_cycle: slot % cannot report to itself via parent_slot_id', new.id;
      end if;
      select parent_slot_id into current_id from public.position_slots where id = current_id;
      depth := depth + 1;
    end loop;
  end if;

  if new.dotted_parent_slot_id is not null then
    if new.dotted_parent_slot_id = new.id then
      raise exception 'org_chart_cycle: slot % cannot have a dotted line to itself', new.id;
    end if;
    current_id := new.dotted_parent_slot_id;
    depth := 0;
    while current_id is not null and depth < 1000 loop
      if current_id = new.id then
        raise exception 'org_chart_cycle: slot % cannot have a dotted line into its own reporting chain', new.id;
      end if;
      select parent_slot_id into current_id from public.position_slots where id = current_id;
      depth := depth + 1;
    end loop;
  end if;

  return new;
end;
$$;

drop trigger if exists org_chart_prevent_cycle_trg on public.position_slots;
create trigger org_chart_prevent_cycle_trg
  before insert or update of parent_slot_id, dotted_parent_slot_id on public.position_slots
  for each row
  execute function public.org_chart_prevent_cycle();

-- 4. Permission -----------------------------------------------------------------------------
-- Dibuat sebagai no-op aman bila tabel permissions/roles/role_permissions belum berisi baris
-- yang relevan (mis. kode peran hcgs_owner/hcgs_admin belum ada): INSERT permission tetap
-- jalan, tapi baris role_permissions hanya dibuat untuk peran yang memang sudah ada.

insert into public.permissions (code, description) values
  ('org.chart.read', 'Lihat org chart (bagan dan tabel struktur jabatan)'),
  ('org.chart.edit', 'Ubah struktur org chart: atasan, garis putus, tambah/nonaktifkan slot'),
  ('org.position.edit', 'Ubah nama atau level jabatan (positions)')
on conflict (code) do nothing;

insert into public.role_permissions (role_id, permission_code)
select r.id, p.code
from public.roles r
cross join (values ('org.chart.read'), ('org.chart.edit'), ('org.position.edit')) as p(code)
where r.code in ('hcgs_owner', 'hcgs_admin')
on conflict do nothing;

insert into public.role_permissions (role_id, permission_code)
select r.id, 'org.chart.read'
from public.roles r
where r.code not in ('hcgs_owner', 'hcgs_admin')
on conflict do nothing;

-- Audit trail: reuse audit.log_change() the same way existing RLS-protected tables do.
-- Verify the trigger exists; this migration does not create a new audit mechanism.
-- select tgname from pg_trigger where tgrelid = 'public.position_slot_extra_parents'::regclass;

-- =============================================================================
-- ROLLBACK (jalankan manual, baris per baris, setelah konfirmasi tidak ada data bergantung)
-- =============================================================================
-- delete from public.role_permissions where permission_code in ('org.chart.read','org.chart.edit','org.position.edit');
-- delete from public.permissions where code in ('org.chart.read','org.chart.edit','org.position.edit');
-- drop trigger if exists org_chart_prevent_cycle_trg on public.position_slots;
-- drop function if exists public.org_chart_prevent_cycle();
-- drop policy if exists position_slot_extra_parents_write on public.position_slot_extra_parents;
-- drop policy if exists position_slot_extra_parents_select on public.position_slot_extra_parents;
-- drop table if exists public.position_slot_extra_parents;
-- alter table public.position_slots drop column if exists dotted_parent_slot_id;

-- =============================================================================
-- Migrasi gabungan dan idempoten: Learning Management Fase 7A
-- Sumber: D:\ERP HRIS\supabase\migrations\0058_tna.sql, 0059_training_certificates.sql,
--         0060_training_requests.sql, 0061_annual_training_plan.sql
--
-- Dibuat untuk disinkronkan ke database target NestJS/Prisma (erp_hris_copy), karena belum
-- diketahui pasti apakah 6 tabel berikut sudah ada di sana: tna_cycles, tna_results,
-- training_requests, annual_training_plans, annual_training_plan_items,
-- annual_training_plan_item_sources, serta kolom employee_documents.learning_item_id.
--
-- Aman dijalankan berulang kali (idempoten): tabel pakai IF NOT EXISTS, index pakai
-- IF NOT EXISTS, fungsi pakai OR REPLACE, view pakai OR REPLACE, policy dan trigger
-- di-drop dulu sebelum dibuat ulang, kolom employee_documents.learning_item_id dicek dulu
-- keberadaannya sebelum ditambahkan.
--
-- PRASYARAT yang harus sudah ada di database target sebelum migrasi ini dijalankan:
--   - Tabel: companies, performance_cycles, employees, positions, competencies,
--     competency_levels, learning_items, departments, curricula, employee_documents
--   - Fungsi: has_permission(), caller_is_active(), current_company_id(), current_employee_id(),
--     learning_assert_manage(), performance_placement(), performance_track(),
--     competency_level_for(), company_of_employee()
--   - View: v_position_training_matrix
--   - Schema audit dengan fungsi audit.log_change()
-- Jalankan dulu: SELECT to_regclass('public.learning_items'); -- harus tidak NULL
--
-- Cara pakai:
--   psql "$DATABASE_URL" -f 00_learning_fase7a_idempotent.sql
-- =============================================================================

-- 0058: siklus Training Needs Analysis (TNA) dan potret gap kompetensi, Learning Management Fase 7A.
-- TNA membandingkan skor atasan terakhir karyawan jalur staff (performance_form_competencies.manager_score)
-- dengan syarat kompetensi jabatannya (position_competency_requirements, migrasi 0057) dan membekukan hasilnya
-- sebagai potret per siklus. Hanya jalur staff yang diproses, ditentukan performance_track dari job_levels.
-- Tabel hanya ditulis lewat fungsi definer. tna_results memegang data gap per karyawan yang setara sensitifnya
-- dengan performance_form_competencies, jadi RLS select hanya untuk pemegang learning.read, bukan satu company.

-- 1. Tabel -------------------------------------------------------------------------------------

create table if not exists public.tna_cycles (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies (id),
  year integer not null check (year between 2000 and 2100),
  performance_cycle_id uuid,
  status text not null default 'draft' check (status in ('draft', 'active', 'closed')),
  closed_at timestamptz,
  created_at timestamptz not null default now(),
  unique (company_id, year),
  unique (id, company_id),
  foreign key (performance_cycle_id, company_id) references public.performance_cycles (id, company_id)
);

comment on table public.tna_cycles is
  'Siklus TNA tahunan per company. performance_cycle_id bila terisi membatasi generate_tna hanya memakai form dari siklus kinerja itu, bila kosong memakai form terakhir dari siklus kinerja mana pun. Status closed menolak generate_tna baru (55000).';

create table if not exists public.tna_results (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null,
  tna_cycle_id uuid not null,
  employee_id uuid not null references public.employees (id) on delete restrict,
  position_id uuid not null references public.positions (id),
  competency_id uuid not null,
  required_level_code text not null,
  current_level_code text,
  current_score numeric(3, 1),
  has_gap boolean not null,
  recommended_learning_item_id uuid,
  note text,
  is_overridden boolean not null default false,
  unique (tna_cycle_id, employee_id, competency_id),
  foreign key (tna_cycle_id, company_id) references public.tna_cycles (id, company_id) on delete cascade,
  foreign key (competency_id, company_id) references public.competencies (id, company_id),
  foreign key (company_id, required_level_code) references public.competency_levels (company_id, code),
  foreign key (company_id, current_level_code) references public.competency_levels (company_id, code),
  foreign key (recommended_learning_item_id, company_id) references public.learning_items (id, company_id)
);
create index if not exists tna_results_employee_idx on public.tna_results (employee_id);
create index if not exists tna_results_item_idx on public.tna_results (recommended_learning_item_id) where recommended_learning_item_id is not null;

comment on table public.tna_results is
  'Potret gap kompetensi per karyawan staff per kompetensi disyaratkan jabatannya, dibekukan saat generate_tna dijalankan. current_level_code dan current_score kosong berarti karyawan belum punya skor atasan yang relevan, has_gap tetap benar pada kondisi itu. is_overridden benar berarti baris sudah disunting manual lewat set_tna_recommendation dan tidak ditimpa generate_tna berikutnya.';

-- 2. RLS dan audit -----------------------------------------------------------------------------

-- tna_cycles berisi metadata siklus (tahun, status), dibaca luas seperti performance_cycles: company sendiri
-- atau pemegang learning.read company lain.
alter table public.tna_cycles enable row level security;
drop policy if exists tna_cycles_select on public.tna_cycles;
create policy tna_cycles_select on public.tna_cycles for select
  using (public.caller_is_active() and (company_id = public.current_company_id() or public.has_permission('learning.read', company_id)));
drop trigger if exists audit_tna_cycles on public.tna_cycles;
create trigger audit_tna_cycles after insert or update or delete on public.tna_cycles
  for each row execute function audit.log_change();

-- tna_results berisi skor dan gap per karyawan, setara sensitifnya dengan performance_form_competencies.
-- Dibaca HANYA oleh pemegang learning.read di company itu, bukan karyawan company sendiri secara umum
-- (beda dari pola "company sendiri atau pemegang izin" di tabel master learning lain).
alter table public.tna_results enable row level security;
drop policy if exists tna_results_select on public.tna_results;
create policy tna_results_select on public.tna_results for select
  using (public.caller_is_active() and public.has_permission('learning.read', company_id));
drop trigger if exists audit_tna_results on public.tna_results;
create trigger audit_tna_results after insert or update or delete on public.tna_results
  for each row execute function audit.log_change();

-- 3. Fungsi penulis ----------------------------------------------------------------------------

-- Buat siklus TNA sebuah tahun. performance_cycle_id bila diisi harus milik company yang sama.
-- Tahun ganda ditolak oleh kendala unik (company_id, year), muncul sebagai 23505.
create or replace function public.create_tna_cycle(p_company uuid, p_year integer, p_performance_cycle uuid) returns uuid
language plpgsql security definer set search_path = public, app, pg_temp
as $$
declare
  v_id uuid;
begin
  perform public.learning_assert_manage(p_company);
  if p_year is null or p_year not between 2000 and 2100 then
    raise exception 'Tahun siklus TNA tidak valid' using errcode = '22023';
  end if;
  if p_performance_cycle is not null and not exists (
    select 1 from public.performance_cycles c where c.id = p_performance_cycle and c.company_id = p_company
  ) then
    raise exception 'Siklus kinerja harus milik company yang sama' using errcode = '23514';
  end if;
  insert into public.tna_cycles (company_id, year, performance_cycle_id)
  values (p_company, p_year, p_performance_cycle)
  returning id into v_id;
  return v_id;
end
$$;
revoke execute on function public.create_tna_cycle(uuid, integer, uuid) from public;

-- Hasilkan atau perbarui potret gap kompetensi seluruh karyawan jalur staff berpenempatan aktif.
-- Untuk tiap syarat kompetensi jabatan karyawan itu: skor diambil dari performance_form_competencies.manager_score
-- pada form berstatus finalized atau acknowledged TERAKHIR milik karyawan (dibatasi ke performance_cycle_id siklus
-- TNA ini bila terisi), level dipetakan lewat competency_level_for. has_gap benar bila level sekarang kosong atau
-- sort_order-nya lebih kecil dari sort_order level syarat. Rekomendasi diambil dari learning_item_competencies
-- yang target_level_code-nya ber-sort_order sama atau lebih tinggi dari syarat, pelatihan terpendek menang.
-- Baris yang is_overridden benar (sudah disunting set_tna_recommendation) dilewati, tidak ditimpa.
-- Mengembalikan jumlah baris yang ditulis (dibuat atau diperbarui, tidak termasuk yang dilewati).
create or replace function public.generate_tna(p_tna_cycle uuid) returns integer
language plpgsql security definer set search_path = public, app, pg_temp
as $$
declare
  v_c public.tna_cycles%rowtype;
  v_n integer;
begin
  select * into v_c from public.tna_cycles where id = p_tna_cycle for update;
  if not found then
    raise exception 'Siklus TNA tidak ditemukan' using errcode = 'no_data_found';
  end if;
  perform public.learning_assert_manage(v_c.company_id);
  if v_c.status = 'closed' then
    raise exception 'Siklus TNA sudah ditutup, tidak dapat menjalankan generate' using errcode = '55000';
  end if;

  with eligible as (
    select e.id as employee_id, pl.position_id
    from public.employees e
    cross join lateral public.performance_placement(e.id, (now() at time zone 'Asia/Makassar')::date) pl
    where e.company_id = v_c.company_id and e.status = 'active'
      and pl.position_id is not null
      and public.performance_track(pl.job_level_id) = 'staff'
  ),
  req as (
    select el.employee_id, el.position_id, r.competency_id, r.required_level_code, rl.sort_order as required_sort
    from eligible el
    join public.position_competency_requirements r on r.position_id = el.position_id and r.company_id = v_c.company_id
    join public.competency_levels rl on rl.company_id = v_c.company_id and rl.code = r.required_level_code
  ),
  scored as (
    select req.employee_id, req.position_id, req.competency_id, req.required_level_code, req.required_sort,
      fc.manager_score as current_score,
      public.competency_level_for(v_c.company_id, fc.manager_score) as current_level_code
    from req
    left join lateral (
      select pfc.manager_score
      from public.performance_form_competencies pfc
      join public.performance_forms f on f.id = pfc.form_id
      where f.employee_id = req.employee_id and pfc.competency_id = req.competency_id
        and f.status in ('finalized', 'acknowledged')
        and (v_c.performance_cycle_id is null or f.cycle_id = v_c.performance_cycle_id)
      order by coalesce(f.acknowledged_at, f.finalized_at) desc, f.created_at desc
      limit 1
    ) fc on true
  ),
  computed as (
    select s.*, cl.sort_order as current_sort
    from scored s
    left join public.competency_levels cl on cl.company_id = v_c.company_id and cl.code = s.current_level_code
  ),
  final as (
    select c.*, (c.current_sort is null or c.current_sort < c.required_sort) as has_gap
    from computed c
  ),
  recommended as (
    select f.*, (
      select lic.learning_item_id
      from public.learning_item_competencies lic
      join public.learning_items li on li.id = lic.learning_item_id and li.company_id = v_c.company_id
      join public.competency_levels tgt on tgt.company_id = v_c.company_id and tgt.code = lic.target_level_code
      where lic.competency_id = f.competency_id and lic.company_id = v_c.company_id
        and tgt.sort_order >= f.required_sort
      order by li.duration_hours asc, li.code asc
      limit 1
    ) as recommended_learning_item_id
    from final f
  )
  insert into public.tna_results (
    company_id, tna_cycle_id, employee_id, position_id, competency_id,
    required_level_code, current_level_code, current_score, has_gap, recommended_learning_item_id
  )
  select v_c.company_id, p_tna_cycle, r.employee_id, r.position_id, r.competency_id,
    r.required_level_code, r.current_level_code, r.current_score, r.has_gap, r.recommended_learning_item_id
  from recommended r
  on conflict (tna_cycle_id, employee_id, competency_id) do update set
    position_id = excluded.position_id,
    required_level_code = excluded.required_level_code,
    current_level_code = excluded.current_level_code,
    current_score = excluded.current_score,
    has_gap = excluded.has_gap,
    recommended_learning_item_id = excluded.recommended_learning_item_id
  where public.tna_results.is_overridden = false;
  get diagnostics v_n = row_count;
  return v_n;
end
$$;
revoke execute on function public.generate_tna(uuid) from public;

-- Setel rekomendasi dan catatan sebuah baris hasil TNA secara manual. Menandai is_overridden benar sehingga
-- generate_tna berikutnya tidak menimpa baris ini.
create or replace function public.set_tna_recommendation(p_result uuid, p_learning_item uuid, p_note text) returns void
language plpgsql security definer set search_path = public, app, pg_temp
as $$
declare
  v_r public.tna_results%rowtype;
  v_status text;
begin
  select * into v_r from public.tna_results where id = p_result for update;
  if not found then
    raise exception 'Hasil TNA tidak ditemukan' using errcode = 'no_data_found';
  end if;
  perform public.learning_assert_manage(v_r.company_id);
  select status into v_status from public.tna_cycles where id = v_r.tna_cycle_id;
  if v_status = 'closed' then
    raise exception 'Siklus TNA sudah ditutup, rekomendasi tidak dapat diubah' using errcode = '55000';
  end if;
  if p_learning_item is not null and not exists (
    select 1 from public.learning_items i where i.id = p_learning_item and i.company_id = v_r.company_id
  ) then
    raise exception 'Butir pelatihan harus milik company yang sama' using errcode = '23514';
  end if;
  update public.tna_results
     set recommended_learning_item_id = p_learning_item, note = p_note, is_overridden = true
   where id = p_result;
end
$$;
revoke execute on function public.set_tna_recommendation(uuid, uuid, text) from public;

-- Tutup siklus TNA. Siklus yang sudah closed ditolak (55000).
create or replace function public.close_tna_cycle(p_tna_cycle uuid) returns void
language plpgsql security definer set search_path = public, app, pg_temp
as $$
declare
  v_c public.tna_cycles%rowtype;
begin
  select * into v_c from public.tna_cycles where id = p_tna_cycle for update;
  if not found then
    raise exception 'Siklus TNA tidak ditemukan' using errcode = 'no_data_found';
  end if;
  perform public.learning_assert_manage(v_c.company_id);
  if v_c.status = 'closed' then
    raise exception 'Siklus TNA sudah ditutup' using errcode = '55000';
  end if;
  update public.tna_cycles set status = 'closed', closed_at = now() where id = p_tna_cycle;
end
$$;
revoke execute on function public.close_tna_cycle(uuid) from public;

-- 4. View --------------------------------------------------------------------------------------

-- Bentuk terbaca potret TNA. current_level_code, current_score, dan has_gap dibekukan saat generate_tna
-- dijalankan, tidak berubah walau skor atasan karyawan berubah setelahnya.
create or replace view public.v_tna_results with (security_invoker = true) as
select
  tr.id, tr.company_id, tr.tna_cycle_id, tc.year, tc.status as cycle_status,
  tr.employee_id, e.employee_no, ep.full_name as employee_name,
  tr.position_id, p.title as position_title,
  tr.competency_id, c.code as competency_code, c.name as competency_name,
  tr.required_level_code, tr.current_level_code, tr.current_score, tr.has_gap,
  tr.recommended_learning_item_id, li.code as recommended_item_code, li.title as recommended_item_title,
  tr.note, tr.is_overridden
from public.tna_results tr
join public.tna_cycles tc on tc.id = tr.tna_cycle_id
join public.employees e on e.id = tr.employee_id
left join public.employee_personal ep on ep.employee_id = tr.employee_id
join public.positions p on p.id = tr.position_id
join public.competencies c on c.id = tr.competency_id
left join public.learning_items li on li.id = tr.recommended_learning_item_id;

comment on view public.v_tna_results is
  'Bentuk terbaca potret TNA yang dibekukan saat generate_tna dijalankan. current_level_code, current_score, dan has_gap TIDAK mengikuti perubahan skor atasan setelah generate (bandingkan dengan v_tna_gap_live yang selalu terkini). Mewarisi RLS tna_results: hanya terbaca pemegang learning.read, bukan seluruh karyawan company.';

-- Versi hidup: current_level_code, current_score, dan has_gap dihitung ULANG dari skor atasan terkini setiap
-- kali view ini dibaca, sedangkan employee, position, competency, dan required_level_code tetap mengikuti
-- baris potret tna_results sebagai acuan. Dipakai membandingkan potret lama dengan kondisi terkini.
create or replace view public.v_tna_gap_live with (security_invoker = true) as
select
  tr.id as tna_result_id, tr.company_id, tr.tna_cycle_id, tr.employee_id, tr.position_id, tr.competency_id,
  tr.required_level_code,
  fc.manager_score as current_score,
  public.competency_level_for(tr.company_id, fc.manager_score) as current_level_code,
  (
    public.competency_level_for(tr.company_id, fc.manager_score) is null
    or (select sort_order from public.competency_levels cl
          where cl.company_id = tr.company_id and cl.code = public.competency_level_for(tr.company_id, fc.manager_score))
       < (select sort_order from public.competency_levels cl2
            where cl2.company_id = tr.company_id and cl2.code = tr.required_level_code)
  ) as has_gap
from public.tna_results tr
join public.tna_cycles tc on tc.id = tr.tna_cycle_id
left join lateral (
  select pfc.manager_score
  from public.performance_form_competencies pfc
  join public.performance_forms f on f.id = pfc.form_id
  where f.employee_id = tr.employee_id and pfc.competency_id = tr.competency_id
    and f.status in ('finalized', 'acknowledged')
    and (tc.performance_cycle_id is null or f.cycle_id = tc.performance_cycle_id)
  order by coalesce(f.acknowledged_at, f.finalized_at) desc, f.created_at desc
  limit 1
) fc on true;

comment on view public.v_tna_gap_live is
  'Gap kompetensi karyawan dihitung ulang dari skor atasan TERKINI pada setiap pembacaan, berbeda dari v_tna_results yang membekukan nilai saat generate_tna dijalankan. Baris mengikuti baris tna_results yang ada (employee, position, competency, required_level_code sebagai acuan), bukan dihitung dari posisi atau syarat terkini.';


-- 0059: penautan sertifikat employee_documents ke katalog pelatihan dan kewajiban pelatihan jatuh tempo,
-- Learning Management Fase 7A. employee_documents tidak punya company_id, jadi learning_item_id berupa
-- kunci asing biasa dan kecocokan company dijaga fungsi penaut, bukan kunci asing komposit.
-- training_due_rows memeriksa has_permission('learning.read', company_id) sendiri sehingga pemegang
-- learning.read tetap melihat status jatuh tempo walau tidak memegang employee_document.read (18.4).

-- 1. Kolom tautan --------------------------------------------------------------------------------

do $$
begin
  if not exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'employee_documents' and column_name = 'learning_item_id'
  ) then
    alter table public.employee_documents
      add column learning_item_id uuid references public.learning_items (id);
  end if;
end
$$;
create index if not exists employee_documents_learning_item_idx on public.employee_documents (learning_item_id)
  where learning_item_id is not null;

comment on column public.employee_documents.learning_item_id is
  'Penunjuk opsional ke katalog pelatihan yang menerbitkan sertifikat ini. Bukan tempat penyimpanan kedua. Kecocokan company diperiksa link_training_certificate karena employee_documents tidak punya company_id.';

-- 2. Fungsi penaut --------------------------------------------------------------------------------

-- Kaitkan dokumen sertifikat yang sudah ada ke butir pelatihan katalog, untuk pemegang learning.manage.
-- Dokumen dan pelatihan harus milik company yang sama, diperiksa di sini karena employee_documents tidak
-- punya company_id. p_learning_item kosong melepas kaitan yang ada.
create or replace function public.link_training_certificate(p_document uuid, p_learning_item uuid) returns void
language plpgsql security definer set search_path = public, app, pg_temp
as $$
declare
  v_doc_co uuid;
  v_item_co uuid;
begin
  select public.company_of_employee(d.employee_id) into v_doc_co
  from public.employee_documents d where d.id = p_document;
  if v_doc_co is null then
    raise exception 'Dokumen tidak ditemukan' using errcode = 'no_data_found';
  end if;
  perform public.learning_assert_manage(v_doc_co);
  if p_learning_item is not null then
    select company_id into v_item_co from public.learning_items where id = p_learning_item;
    if v_item_co is null then
      raise exception 'Butir pelatihan tidak ditemukan' using errcode = 'no_data_found';
    end if;
    if v_item_co <> v_doc_co then
      raise exception 'Dokumen dan pelatihan harus milik company yang sama' using errcode = '23514';
    end if;
  end if;
  update public.employee_documents set learning_item_id = p_learning_item where id = p_document;
end
$$;
revoke execute on function public.link_training_certificate(uuid, uuid) from public;

-- 3. Kewajiban pelatihan jatuh tempo ----------------------------------------------------------------

-- Baris kewajiban pelatihan wajib (is_required benar di v_position_training_matrix, learning_item_id terisi)
-- tiap karyawan staff berpenempatan aktif, dicocokkan dengan sertifikat employee_documents terbaru (issue_date
-- terbaru) yang tertaut ke butir itu. Fungsi memeriksa has_permission('learning.read', company_id) SENDIRI dan
-- mengembalikan nol baris bila tidak berwenang, dipanggil lewat definer sehingga RLS employee_documents
-- (employee_document.read) tidak menghalangi pemegang learning.read melihat status jatuh tempo (18.4).
-- Hanya status dan tanggal yang dikembalikan, bukan isi dokumen. Masa berlaku dipilih dari yang paling
-- spesifik: validity_months hasil v_position_training_matrix (sudah menyelesaikan matriks, kurikulum, dan
-- katalog), lalu jatuh tempo memakai expiry_date penerbit bila terisi, selain itu issue_date ditambah masa
-- berlaku. Pelatihan yang is_certifying salah atau tanpa dokumen tertaut berstatus no_data. Ambang due_soon
-- 90 hari dihitung terhadap tanggal hari ini Asia/Makassar.
create or replace function public.training_due_rows()
returns table (
  company_id uuid, employee_id uuid, position_id uuid, learning_item_id uuid,
  requirement_type text, source_kind text, due_date date, status text
)
language plpgsql stable security definer set search_path = public, app, pg_temp
as $$
declare
  v_today date := (now() at time zone 'Asia/Makassar')::date;
begin
  return query
  with eligible as (
    select e.id as employee_id, e.company_id, pl.position_id
    from public.employees e
    cross join lateral public.performance_placement(e.id, v_today) pl
    where e.status = 'active'
      and pl.position_id is not null
      and public.performance_track(pl.job_level_id) = 'staff'
      and public.has_permission('learning.read', e.company_id)
  ),
  oblig as (
    select el.employee_id, el.company_id, el.position_id,
      m.learning_item_id, m.requirement_type, m.source_kind, m.validity_months, i.is_certifying
    from eligible el
    join public.v_position_training_matrix m
      on m.company_id = el.company_id and m.position_id = el.position_id
     and m.is_required = true and m.learning_item_id is not null
    join public.learning_items i on i.id = m.learning_item_id and i.company_id = el.company_id
  ),
  doc as (
    select o.*, d.issue_date, d.expiry_date
    from oblig o
    left join lateral (
      select ed.issue_date, ed.expiry_date
      from public.employee_documents ed
      where ed.employee_id = o.employee_id and ed.learning_item_id = o.learning_item_id
        and ed.doc_type = 'sertifikat' and ed.deleted_at is null
      order by ed.issue_date desc nulls last, ed.created_at desc
      limit 1
    ) d on true
  ),
  computed as (
    select
      d.*,
      (d.is_certifying and (d.issue_date is not null or d.expiry_date is not null)) as has_doc,
      case
        when d.expiry_date is not null then d.expiry_date
        when d.issue_date is not null and d.validity_months is not null
          then (d.issue_date + (d.validity_months || ' months')::interval)::date
        else null
      end as computed_due_date
    from doc d
  )
  select
    c.company_id, c.employee_id, c.position_id, c.learning_item_id, c.requirement_type, c.source_kind,
    case when c.has_doc then c.computed_due_date else null end as due_date,
    case
      when not c.has_doc then 'no_data'
      when c.computed_due_date is null then 'ok'
      when c.computed_due_date < v_today then 'overdue'
      when c.computed_due_date <= v_today + 90 then 'due_soon'
      else 'ok'
    end as status
  from computed c;
end
$$;
revoke execute on function public.training_due_rows() from public;

-- 4. View -------------------------------------------------------------------------------------------

-- Bentuk terbaca kewajiban pelatihan jatuh tempo. status bernilai persis salah satu dari ok, due_soon,
-- overdue, atau no_data. Membaca training_due_rows yang definer dan memeriksa learning.read sendiri,
-- jadi RLS employee_documents (employee_document.read) tidak membatasi pemegang learning.read.
create or replace view public.v_mandatory_training_due with (security_invoker = true) as
select * from public.training_due_rows();

comment on view public.v_mandatory_training_due is
  'Kewajiban pelatihan wajib per karyawan staff beserta status sertifikatnya. status bernilai persis salah satu dari ok, due_soon, overdue, atau no_data. Membaca training_due_rows yang definer dan memeriksa learning.read sendiri, bukan tabel dokumen langsung.';


-- 0060: permintaan pelatihan ad hoc per departemen, Learning Management Fase 7A.
-- Kepala departemen atau pemegang learning.request mengajukan permintaan untuk departemennya, pemegang
-- learning.manage memutuskannya. planned adalah status masa depan (dipakai rencana tahunan/anggaran,
-- tugas berikutnya), tidak ada transisi ke status itu di migrasi ini, kolom dan constraint hanya menyediakannya.

-- 1. Tabel -------------------------------------------------------------------------------------

create table if not exists public.training_requests (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies (id),
  year integer not null check (year between 2000 and 2100),
  department_id uuid not null references public.departments (id),
  requested_by uuid not null references public.employees (id),
  learning_item_id uuid,
  title text,
  reason text,
  target_track text not null check (target_track in ('staff', 'crew', 'mixed')),
  target_participants integer not null check (target_participants > 0),
  estimated_cost numeric(14, 2) check (estimated_cost >= 0),
  status text not null default 'submitted' check (status in ('submitted', 'approved', 'rejected', 'planned')),
  decided_by uuid references public.employees (id),
  decided_at timestamptz,
  decision_note text,
  created_at timestamptz not null default now(),
  unique (id, company_id),
  foreign key (learning_item_id, company_id) references public.learning_items (id, company_id),
  constraint training_requests_title_check check (learning_item_id is not null or btrim(coalesce(title, '')) <> '')
);
create index if not exists training_requests_department_idx on public.training_requests (department_id);
create index if not exists training_requests_item_idx on public.training_requests (learning_item_id) where learning_item_id is not null;

comment on table public.training_requests is
  'Permintaan pelatihan ad hoc per departemen. estimated_cost adalah total biaya butir, bukan biaya per peserta. Ditulis hanya lewat submit_training_request dan decide_training_request. Status planned belum dipakai di sini, disediakan untuk rencana tahunan tugas berikutnya.';

-- 2. RLS dan audit -----------------------------------------------------------------------------

-- Terbaca pemegang learning.read di company itu, atau kepala departemen bagi permintaan departemennya sendiri
-- saja (bukan departemen lain), walau kepala departemen itu tidak memegang learning.read.
alter table public.training_requests enable row level security;
drop policy if exists training_requests_select on public.training_requests;
create policy training_requests_select on public.training_requests for select
  using (
    public.caller_is_active() and (
      public.has_permission('learning.read', company_id)
      or exists (
        select 1 from public.departments d
        where d.id = department_id and d.head_employee_id = public.current_employee_id()
      )
    )
  );
drop trigger if exists audit_training_requests on public.training_requests;
create trigger audit_training_requests after insert or update or delete on public.training_requests
  for each row execute function audit.log_change();

-- 3. Fungsi ------------------------------------------------------------------------------------

-- Ajukan permintaan pelatihan ad hoc untuk sebuah departemen. Pengaju wajib karyawan aktif dan memegang
-- learning.request, atau menjadi head_employee_id departemen itu (42501 selain itu). learning_item_id kosong
-- wajib mengisi title (22023). target_participants harus lebih dari nol (22023). learning_item_id terisi harus
-- milik company yang sama dengan departemen (23514).
create or replace function public.submit_training_request(
  p_department uuid, p_year integer, p_learning_item uuid, p_title text, p_reason text,
  p_track text, p_participants integer, p_cost numeric
) returns uuid
language plpgsql security definer set search_path = public, app, pg_temp
as $$
declare
  v_d public.departments%rowtype;
  v_item_co uuid;
  v_id uuid;
begin
  select * into v_d from public.departments where id = p_department;
  if v_d.id is null then
    raise exception 'Departemen tidak ditemukan' using errcode = 'no_data_found';
  end if;
  if not (
    public.caller_is_active() and (
      public.has_permission('learning.request', v_d.company_id)
      or (v_d.head_employee_id is not null and v_d.head_employee_id = public.current_employee_id())
    )
  ) then
    raise exception 'Tidak berwenang mengajukan permintaan pelatihan departemen ini' using errcode = '42501';
  end if;
  if p_learning_item is not null then
    select company_id into v_item_co from public.learning_items where id = p_learning_item;
    if v_item_co is null then
      raise exception 'Butir pelatihan tidak ditemukan' using errcode = 'no_data_found';
    end if;
    if v_item_co <> v_d.company_id then
      raise exception 'Butir pelatihan harus milik company yang sama dengan departemen' using errcode = '23514';
    end if;
  elsif p_title is null or btrim(p_title) = '' then
    raise exception 'Judul wajib diisi bila tanpa butir pelatihan katalog' using errcode = '22023';
  end if;
  if p_track is null or p_track not in ('staff', 'crew', 'mixed') then
    raise exception 'Jalur target harus staff, crew, atau mixed' using errcode = '22023';
  end if;
  if p_participants is null or p_participants <= 0 then
    raise exception 'Jumlah target peserta harus lebih dari nol' using errcode = '22023';
  end if;
  if p_year is null or p_year not between 2000 and 2100 then
    raise exception 'Tahun permintaan tidak valid' using errcode = '22023';
  end if;
  if p_cost is not null and p_cost < 0 then
    raise exception 'Estimasi biaya tidak boleh negatif' using errcode = '22023';
  end if;
  insert into public.training_requests (
    company_id, year, department_id, requested_by, learning_item_id, title, reason,
    target_track, target_participants, estimated_cost
  ) values (
    v_d.company_id, p_year, p_department, public.current_employee_id(), p_learning_item,
    nullif(btrim(coalesce(p_title, '')), ''), p_reason, p_track, p_participants, p_cost
  ) returning id into v_id;
  return v_id;
end
$$;
revoke execute on function public.submit_training_request(uuid, integer, uuid, text, text, text, integer, numeric) from public;

-- Putuskan permintaan pelatihan, hanya pemegang learning.manage (42501 selain itu). Permintaan yang statusnya
-- sudah bukan submitted (sudah diputus sebelumnya) ditolak (55000), tidak ada ubah keputusan.
create or replace function public.decide_training_request(p_request uuid, p_approve boolean, p_note text) returns void
language plpgsql security definer set search_path = public, app, pg_temp
as $$
declare
  v_r public.training_requests%rowtype;
begin
  select * into v_r from public.training_requests where id = p_request for update;
  if not found then
    raise exception 'Permintaan pelatihan tidak ditemukan' using errcode = 'no_data_found';
  end if;
  perform public.learning_assert_manage(v_r.company_id);
  if v_r.status <> 'submitted' then
    raise exception 'Permintaan yang sudah diputus tidak dapat diputus lagi' using errcode = '55000';
  end if;
  update public.training_requests
     set status = case when p_approve then 'approved' else 'rejected' end,
         decided_by = public.current_employee_id(),
         decided_at = now(),
         decision_note = p_note
   where id = p_request;
end
$$;
revoke execute on function public.decide_training_request(uuid, boolean, text) from public;


-- 0061: rencana pelatihan tahunan, anggaran, dan ringkasan kebutuhan, Learning Management Fase 7A.
-- Rencana menggabungkan tiga sumber kebutuhan (gap TNA, kewajiban matriks jatuh tempo, permintaan departemen
-- disetujui) menjadi butir rencana beranggaran, lalu mengalir ke mesin persetujuan yang sudah ada (approval_
-- request_id disiapkan di sini, pengaitannya ke approval_chains menyusul di tugas berikutnya). Rencana dan
-- butirnya setara sensitifnya dengan tna_results dan training_requests, jadi RLS select hanya untuk pemegang
-- learning.read ATAU salah satu dari tiga izin persetujuan learning, karena penyetuju harus melihat isi yang
-- ia putuskan walau tidak memegang learning.read.

-- 1. Tabel -------------------------------------------------------------------------------------

create table if not exists public.annual_training_plans (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies (id),
  year integer not null check (year between 2000 and 2100),
  status text not null default 'draft' check (status in ('draft', 'submitted', 'approved', 'rejected', 'closed')),
  submitted_by uuid references public.employees (id),
  submitted_at timestamptz,
  approval_request_id uuid,
  approved_at timestamptz,
  reopen_reason text,
  note text,
  created_at timestamptz not null default now(),
  unique (id, company_id)
);
-- Satu rencana per company per tahun di antara status selain rejected, sehingga rencana yang ditolak
-- boleh diganti rencana baru di tahun yang sama. Tahun ganda pada status lain ditolak sebagai 23505.
create unique index if not exists annual_training_plans_year_uniq on public.annual_training_plans (company_id, year)
  where status <> 'rejected';

comment on table public.annual_training_plans is
  'Rencana pelatihan tahunan per company. approval_request_id disiapkan untuk pengaitan ke mesin persetujuan tiga langkah pada tugas berikutnya, belum diisi logika apa pun di sini. Rencana approved adalah rencana yang berlaku untuk tahun itu sampai ditutup.';

create table if not exists public.annual_training_plan_items (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null,
  plan_id uuid not null,
  learning_item_id uuid,
  curriculum_id uuid,
  title text,
  department_id uuid not null,
  target_participants integer not null check (target_participants > 0),
  planned_quarter integer not null default 1 check (planned_quarter between 1 and 4),
  estimated_cost numeric(14, 2) check (estimated_cost >= 0),
  actual_cost numeric(14, 2) check (actual_cost >= 0),
  priority text not null default 'medium' check (priority in ('high', 'medium', 'low')),
  status text not null default 'planned' check (status in ('planned', 'scheduled', 'done', 'cancelled')),
  created_at timestamptz not null default now(),
  unique (id, company_id),
  foreign key (plan_id, company_id) references public.annual_training_plans (id, company_id) on delete cascade,
  foreign key (learning_item_id, company_id) references public.learning_items (id, company_id),
  foreign key (curriculum_id, company_id) references public.curricula (id, company_id),
  foreign key (department_id) references public.departments (id),
  constraint annual_training_plan_items_target_check
    check (learning_item_id is not null or curriculum_id is not null or btrim(coalesce(title, '')) <> '')
);
create index if not exists annual_training_plan_items_plan_idx on public.annual_training_plan_items (plan_id);
create index if not exists annual_training_plan_items_dept_idx on public.annual_training_plan_items (department_id);
create index if not exists annual_training_plan_items_item_idx on public.annual_training_plan_items (learning_item_id)
  where learning_item_id is not null;

comment on table public.annual_training_plan_items is
  'Butir rencana pelatihan tahunan. estimated_cost adalah total biaya butir ini, bukan biaya per peserta, sehingga total anggaran rencana cukup dijumlahkan tanpa dikali target_participants. department_id acuan kunci asing biasa karena departments tidak punya unique(id, company_id), kesamaan company diperiksa save_plan_item.';

create table if not exists public.annual_training_plan_item_sources (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null,
  plan_item_id uuid not null,
  source_type text not null check (source_type in ('tna', 'matrix', 'request', 'other')),
  source_ref_id uuid not null,
  created_at timestamptz not null default now(),
  unique (id, company_id),
  unique (plan_item_id, source_type, source_ref_id),
  foreign key (plan_item_id, company_id) references public.annual_training_plan_items (id, company_id) on delete cascade
);
create index if not exists annual_training_plan_item_sources_item_idx on public.annual_training_plan_item_sources (plan_item_id);

comment on table public.annual_training_plan_item_sources is
  'Baris asal kebutuhan yang digabungkan generate_plan_items_from_needs menjadi satu butir rencana. source_ref_id menunjuk baris aslinya: tna_results.id untuk tna, training_requests.id untuk request. training_due_rows() tidak punya kunci baris tersimpan (dihitung, bukan tabel), jadi source_ref_id untuk matrix memakai employee_id karyawan yang kewajibannya menyumbang butir itu.';

-- 2. RLS dan audit -----------------------------------------------------------------------------

do $$
declare
  t text;
begin
  foreach t in array array['annual_training_plans', 'annual_training_plan_items', 'annual_training_plan_item_sources'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('drop policy if exists %I on public.%I', t || '_select', t);
    execute format(
      'create policy %I on public.%I for select using (public.caller_is_active() and ('
      || 'public.has_permission(%L, company_id)'
      || ' or public.has_permission(%L, company_id)'
      || ' or public.has_permission(%L, company_id)'
      || ' or public.has_permission(%L, company_id)'
      || '))',
      t || '_select', t, 'learning.read', 'learning.approve.hr', 'learning.approve.finance', 'learning.approve.management');
    execute format('drop trigger if exists %I on public.%I', 'audit_' || t, t);
    execute format('create trigger %I after insert or update or delete on public.%I for each row execute function audit.log_change()',
      'audit_' || t, t);
  end loop;
end
$$;

-- 3. Fungsi penulis ----------------------------------------------------------------------------

-- Buat rencana pelatihan tahunan baru berstatus draft. Tahun ganda pada company yang sama di antara status
-- selain rejected ditolak oleh indeks unik parsial, muncul sebagai 23505.
create or replace function public.create_annual_training_plan(p_company uuid, p_year integer) returns uuid
language plpgsql security definer set search_path = public, app, pg_temp
as $$
declare
  v_id uuid;
begin
  perform public.learning_assert_manage(p_company);
  if p_year is null or p_year not between 2000 and 2100 then
    raise exception 'Tahun rencana tidak valid' using errcode = '22023';
  end if;
  insert into public.annual_training_plans (company_id, year)
  values (p_company, p_year)
  returning id into v_id;
  return v_id;
end
$$;
revoke execute on function public.create_annual_training_plan(uuid, integer) from public;

-- Simpan butir rencana. p_id kosong berarti buat baru, terisi berarti perbarui baris itu. Hanya pemegang
-- learning.manage (42501 selain itu), dan hanya saat rencana induk berstatus draft (55000 selain itu).
-- Wajib mengisi salah satu dari learning_item_id, curriculum_id, atau title (22023 bila ketiganya kosong).
-- learning_item_id dan curriculum_id yang terisi harus milik company rencana (23514).
create or replace function public.save_plan_item(
  p_plan uuid, p_id uuid, p_learning_item uuid, p_curriculum uuid, p_title text, p_department uuid,
  p_participants integer, p_quarter integer, p_estimated_cost numeric, p_priority text
) returns uuid
language plpgsql security definer set search_path = public, app, pg_temp
as $$
declare
  v_plan public.annual_training_plans%rowtype;
  v_existing public.annual_training_plan_items%rowtype;
  v_item_co uuid;
  v_cur_co uuid;
  v_quarter integer := coalesce(p_quarter, 1);
  v_priority text := coalesce(nullif(btrim(coalesce(p_priority, '')), ''), 'medium');
  v_title text := nullif(btrim(coalesce(p_title, '')), '');
  v_id uuid;
begin
  select * into v_plan from public.annual_training_plans where id = p_plan for update;
  if not found then
    raise exception 'Rencana tidak ditemukan' using errcode = 'no_data_found';
  end if;
  perform public.learning_assert_manage(v_plan.company_id);
  if v_plan.status <> 'draft' then
    raise exception 'Butir rencana hanya dapat diubah saat rencana berstatus draft' using errcode = '55000';
  end if;

  if p_id is not null then
    select * into v_existing from public.annual_training_plan_items where id = p_id for update;
    if not found then
      raise exception 'Butir rencana tidak ditemukan' using errcode = 'no_data_found';
    end if;
    if v_existing.plan_id <> p_plan then
      raise exception 'Butir rencana harus milik rencana yang sama' using errcode = '23514';
    end if;
  end if;

  if p_learning_item is not null then
    select company_id into v_item_co from public.learning_items where id = p_learning_item;
    if v_item_co is null then
      raise exception 'Butir pelatihan tidak ditemukan' using errcode = 'no_data_found';
    end if;
    if v_item_co <> v_plan.company_id then
      raise exception 'Butir pelatihan harus milik company yang sama dengan rencana' using errcode = '23514';
    end if;
  end if;
  if p_curriculum is not null then
    select company_id into v_cur_co from public.curricula where id = p_curriculum;
    if v_cur_co is null then
      raise exception 'Kurikulum tidak ditemukan' using errcode = 'no_data_found';
    end if;
    if v_cur_co <> v_plan.company_id then
      raise exception 'Kurikulum harus milik company yang sama dengan rencana' using errcode = '23514';
    end if;
  end if;
  if p_learning_item is null and p_curriculum is null and v_title is null then
    raise exception 'Judul wajib diisi bila butir rencana tanpa pelatihan katalog atau kurikulum' using errcode = '22023';
  end if;

  if p_department is null or not exists (
    select 1 from public.departments d where d.id = p_department and d.company_id = v_plan.company_id
  ) then
    raise exception 'Departemen harus milik company yang sama dengan rencana' using errcode = '23514';
  end if;

  if p_participants is null or p_participants <= 0 then
    raise exception 'Jumlah target peserta harus lebih dari nol' using errcode = '22023';
  end if;
  if v_quarter not between 1 and 4 then
    raise exception 'Kuartal rencana harus antara 1 dan 4' using errcode = '22023';
  end if;
  if p_estimated_cost is not null and p_estimated_cost < 0 then
    raise exception 'Estimasi biaya tidak boleh negatif' using errcode = '22023';
  end if;
  if v_priority not in ('high', 'medium', 'low') then
    raise exception 'Prioritas harus high, medium, atau low' using errcode = '22023';
  end if;

  if p_id is null then
    insert into public.annual_training_plan_items (
      company_id, plan_id, learning_item_id, curriculum_id, title, department_id,
      target_participants, planned_quarter, estimated_cost, priority
    ) values (
      v_plan.company_id, p_plan, p_learning_item, p_curriculum, v_title, p_department,
      p_participants, v_quarter, p_estimated_cost, v_priority
    ) returning id into v_id;
  else
    update public.annual_training_plan_items set
      learning_item_id = p_learning_item,
      curriculum_id = p_curriculum,
      title = v_title,
      department_id = p_department,
      target_participants = p_participants,
      planned_quarter = v_quarter,
      estimated_cost = p_estimated_cost,
      priority = v_priority
    where id = p_id;
    v_id := p_id;
  end if;
  return v_id;
end
$$;
revoke execute on function public.save_plan_item(uuid, uuid, uuid, uuid, text, uuid, integer, integer, numeric, text) from public;

-- Hapus butir rencana. Hanya pemegang learning.manage (42501 selain itu), dan hanya saat rencana induk
-- berstatus draft (55000 selain itu). Menghapus baris di annual_training_plan_item_sources lewat cascade.
create or replace function public.remove_plan_item(p_item uuid) returns void
language plpgsql security definer set search_path = public, app, pg_temp
as $$
declare
  v_item public.annual_training_plan_items%rowtype;
  v_plan public.annual_training_plans%rowtype;
begin
  select * into v_item from public.annual_training_plan_items where id = p_item for update;
  if not found then
    raise exception 'Butir rencana tidak ditemukan' using errcode = 'no_data_found';
  end if;
  select * into v_plan from public.annual_training_plans where id = v_item.plan_id for update;
  perform public.learning_assert_manage(v_item.company_id);
  if v_plan.status <> 'draft' then
    raise exception 'Butir rencana hanya dapat dihapus saat rencana berstatus draft' using errcode = '55000';
  end if;
  delete from public.annual_training_plan_items where id = p_item;
end
$$;
revoke execute on function public.remove_plan_item(uuid) from public;

-- Ubah kebutuhan menjadi butir rencana secara massal, untuk tahun dan company rencana ini. Mengelompokkan
-- tiga sumber kebutuhan (gap TNA, kewajiban matriks overdue atau due_soon, permintaan departemen approved)
-- per pelatihan dan departemen (lintas source_type), menjumlahkan calon peserta sebagai target_participants,
-- planned_quarter selalu bawaan 1. Tiap baris asal yang menyumbang dicatat satu baris di annual_training_
-- plan_item_sources, sehingga provenansinya tidak hilang walau sudah digabung menjadi satu butir. Kombinasi
-- pelatihan dan departemen yang butirnya SUDAH ADA pada rencana ini dilewati sepenuhnya (tidak ditambah butir
-- baru maupun baris sumber baru), supaya butir yang sudah disunting HCGS tidak tertimpa saat generator
-- dijalankan ulang. Untuk sumber tna dan matrix, calon peserta dihitung distinct employee_id per pelatihan
-- dan departemen SEBELUM dijumlahkan lintas source_type, sejalan dengan candidate_count di v_training_needs_
-- summary, sehingga satu karyawan dengan dua baris gap atau dua baris kewajiban yang merekomendasikan
-- pelatihan yang sama tetap dihitung satu peserta, bukan dua, walau tetap dicatat dua baris sumber. Sumber
-- request tetap dijumlahkan dari target_participants-nya apa adanya karena bukan employee-level. Hanya
-- pemegang learning.manage (42501 selain itu), dan hanya saat rencana berstatus draft (55000 selain itu).
-- Mengembalikan jumlah butir baru yang dibuat.
create or replace function public.generate_plan_items_from_needs(p_plan uuid) returns integer
language plpgsql security definer set search_path = public, app, pg_temp
as $$
declare
  v_plan public.annual_training_plans%rowtype;
  v_today date := (now() at time zone 'Asia/Makassar')::date;
  v_count integer;
begin
  select * into v_plan from public.annual_training_plans where id = p_plan for update;
  if not found then
    raise exception 'Rencana tidak ditemukan' using errcode = 'no_data_found';
  end if;
  perform public.learning_assert_manage(v_plan.company_id);
  if v_plan.status <> 'draft' then
    raise exception 'Butir rencana hanya dapat dibuat saat rencana berstatus draft' using errcode = '55000';
  end if;

  with raw_needs as (
    select tr.recommended_learning_item_id as learning_item_id, pl.department_id,
      'tna'::text as source_type, tr.id as source_ref_id, tr.employee_id, 1 as weight
    from public.tna_results tr
    join public.tna_cycles tc on tc.id = tr.tna_cycle_id
    cross join lateral public.performance_placement(tr.employee_id, v_today) pl
    where tc.company_id = v_plan.company_id and tc.year = v_plan.year
      and tr.has_gap = true and tr.recommended_learning_item_id is not null and pl.department_id is not null
    union all
    select d.learning_item_id, pl.department_id, 'matrix'::text, d.employee_id, d.employee_id, 1
    from public.training_due_rows() d
    cross join lateral public.performance_placement(d.employee_id, v_today) pl
    where d.company_id = v_plan.company_id and extract(year from v_today)::integer = v_plan.year
      and d.status in ('overdue', 'due_soon') and d.learning_item_id is not null and pl.department_id is not null
    union all
    select r.learning_item_id, r.department_id, 'request'::text, r.id, null::uuid, r.target_participants
    from public.training_requests r
    where r.company_id = v_plan.company_id and r.year = v_plan.year
      and r.status = 'approved' and r.learning_item_id is not null
  ),
  -- Dihitung per source_type supaya satu karyawan yang menyumbang lebih dari satu baris gap TNA atau
  -- lebih dari satu baris kewajiban matriks untuk pelatihan dan departemen yang sama tetap dihitung satu
  -- peserta (count distinct employee_id), sejalan dengan candidate_count di v_training_needs_summary.
  -- Sumber request bukan employee-level (satu baris sudah berarti target_participants agregat), jadi
  -- tetap dijumlahkan apa adanya.
  per_source as (
    select learning_item_id, department_id, source_type,
      case when source_type = 'request' then sum(weight) else count(distinct employee_id) end as sub_participants
    from raw_needs
    group by learning_item_id, department_id, source_type
  ),
  grouped as (
    select learning_item_id, department_id, sum(sub_participants)::integer as total_participants
    from per_source
    group by learning_item_id, department_id
  ),
  to_insert as (
    select g.* from grouped g
    where not exists (
      select 1 from public.annual_training_plan_items x
      where x.plan_id = p_plan and x.learning_item_id = g.learning_item_id and x.department_id = g.department_id
    )
  ),
  inserted_items as (
    insert into public.annual_training_plan_items (
      company_id, plan_id, learning_item_id, department_id, title, target_participants, planned_quarter, priority, status
    )
    select v_plan.company_id, p_plan, ti.learning_item_id, ti.department_id, li.title, ti.total_participants, 1, 'medium', 'planned'
    from to_insert ti
    join public.learning_items li on li.id = ti.learning_item_id
    returning id, learning_item_id, department_id
  ),
  inserted_sources as (
    insert into public.annual_training_plan_item_sources (company_id, plan_item_id, source_type, source_ref_id)
    select v_plan.company_id, ii.id, rn.source_type, rn.source_ref_id
    from inserted_items ii
    join raw_needs rn on rn.learning_item_id = ii.learning_item_id and rn.department_id = ii.department_id
    returning 1
  )
  select count(*)::integer into v_count from inserted_items;

  return coalesce(v_count, 0);
end
$$;
revoke execute on function public.generate_plan_items_from_needs(uuid) from public;

-- 4. View --------------------------------------------------------------------------------------

-- Gabungan tiga sumber kebutuhan sebagai bahan penyusunan rencana, satu baris per kombinasi pelatihan,
-- departemen, dan sumber. Gap TNA dan kewajiban matriks dihitung dari jumlah karyawan berbeda yang
-- menyumbangnya (satu baris mewakili satu karyawan), sedangkan permintaan departemen dihitung dari
-- target_participants-nya sendiri (satu baris permintaan yang disetujui SUDAH menjadi angka calon peserta
-- agregat, bukan satu baris per karyawan), sehingga candidate_count tidak berarti persis sama antar
-- source_type walau satuan kolomnya sama. Kewajiban matriks tidak punya tahun sendiri (training_due_rows
-- selalu kondisi terkini), jadi barisnya diberi tahun berjalan (Asia/Makassar) supaya hanya tergabung ke
-- rencana tahun berjalan. Mewarisi RLS tna_results dan training_requests langsung karena security_invoker,
-- training_due_rows memeriksa learning.read sendiri.
create or replace view public.v_training_needs_summary with (security_invoker = true) as
with tna_src as (
  select tc.company_id, tc.year, 'tna'::text as source_type,
    tr.recommended_learning_item_id as learning_item_id, pl.department_id,
    count(distinct tr.employee_id)::integer as candidate_count
  from public.tna_results tr
  join public.tna_cycles tc on tc.id = tr.tna_cycle_id
  cross join lateral public.performance_placement(tr.employee_id, (now() at time zone 'Asia/Makassar')::date) pl
  where tr.has_gap = true and tr.recommended_learning_item_id is not null and pl.department_id is not null
  group by tc.company_id, tc.year, tr.recommended_learning_item_id, pl.department_id
),
matrix_src as (
  select d.company_id, extract(year from (now() at time zone 'Asia/Makassar'))::integer as year,
    'matrix'::text as source_type, d.learning_item_id, pl.department_id,
    count(distinct d.employee_id)::integer as candidate_count
  from public.training_due_rows() d
  cross join lateral public.performance_placement(d.employee_id, (now() at time zone 'Asia/Makassar')::date) pl
  where d.status in ('overdue', 'due_soon') and d.learning_item_id is not null and pl.department_id is not null
  group by d.company_id, d.learning_item_id, pl.department_id
),
request_src as (
  select r.company_id, r.year, 'request'::text as source_type, r.learning_item_id, r.department_id,
    sum(r.target_participants)::integer as candidate_count
  from public.training_requests r
  where r.status = 'approved' and r.learning_item_id is not null
  group by r.company_id, r.year, r.learning_item_id, r.department_id
)
select company_id, year, source_type, learning_item_id, department_id, candidate_count from tna_src
union all
select company_id, year, source_type, learning_item_id, department_id, candidate_count from matrix_src
union all
select company_id, year, source_type, learning_item_id, department_id, candidate_count from request_src;

comment on view public.v_training_needs_summary is
  'Satu baris per kombinasi pelatihan, departemen, dan sumber kebutuhan (tna, matrix, request). Satuan baris ini sama dengan yang dipakai generate_plan_items_from_needs saat membentuk butir rencana. candidate_count untuk tna dan matrix adalah jumlah karyawan berbeda, untuk request adalah target_participants permintaan itu sendiri.';

-- Rencana beserta butir, anggaran, dan totalnya. plan_total_cost adalah jumlah estimated_cost SELURUH butir
-- rencana itu (bukan dikali target_participants di mana pun), diulang pada tiap baris butir lewat fungsi
-- jendela supaya pembaca dapat total rencana tanpa agregasi terpisah. Mewarisi RLS annual_training_plans
-- dan annual_training_plan_items langsung karena security_invoker.
create or replace view public.v_annual_training_plan with (security_invoker = true) as
select
  p.company_id, p.id as plan_id, p.year, p.status,
  i.department_id, i.id as plan_item_id,
  coalesce(li.title, cu.name, i.title) as title,
  i.target_participants, i.planned_quarter, i.estimated_cost, i.actual_cost,
  sum(i.estimated_cost) over (partition by p.id) as plan_total_cost
from public.annual_training_plans p
join public.annual_training_plan_items i on i.plan_id = p.id
left join public.learning_items li on li.id = i.learning_item_id
left join public.curricula cu on cu.id = i.curriculum_id;

comment on view public.v_annual_training_plan is
  'Rencana beserta butir dan anggarannya. plan_total_cost adalah jumlah estimated_cost seluruh butir rencana itu, sama pada setiap baris butir rencana yang sama, tidak dikali target_participants di mana pun.';

/**
 * One-off, idempotent importer for the Sampala "SO ALL DEPT SAMPALA MAR 2026" org
 * structure (136 positions, SAMPALA-ALL view) into the org-chart module's tables
 * (position_slots + employment_history + position_slot_extra_parents), reusing the
 * existing positions/departments/job_levels tables rather than inventing new ones.
 *
 * Source data: prisma/seed-data/sampala-all/{positions.csv,incumbents.csv}, extracted
 * from the PDF org chart (see project memory org-structure-source.md for provenance
 * and known review flags — a handful of rows are flagged for human review in the CSV's
 * `review_note` column and are imported as-is, not silently corrected).
 *
 * This script is NOT run automatically by this PR. It needs a real database connection
 * (DATABASE_URL) and an existing `companies` row to attach the positions to, neither of
 * which exist in the sandbox this module was built in. The CSV data (real employee and
 * organization names) is kept OUTSIDE this repository on purpose — see --csv-dir below —
 * so it is never committed to git. Run it manually, once the company exists, with:
 *
 *   npx tsx scripts/import-org-chart-csv.ts --company-code=SAMPALA --csv-dir=/path/to/folder [--dry-run]
 *
 * --csv-dir must point at a local folder (not tracked by this repo) containing
 * positions.csv and incumbents.csv in the SAMPALA-ALL shape described below.
 *
 * Idempotency: position_slots.code stores the CSV position_id (e.g. "SAMPALA-ALL-006"),
 * so re-running the script against the same company updates existing slots (and their
 * parent/dotted-parent/department links) instead of duplicating them. `positions` rows
 * are matched by (company_id, title) and created once per distinct title; multiple CSV
 * slots sharing a title (e.g. three "KTT/Head of Mining" boxes) correctly share one
 * `positions` row but each get their own `position_slots` row.
 *
 * What this script does NOT do (left for later, on purpose):
 *   - Does not touch employees/employee_personal: incumbent names from incumbents.csv
 *     are recorded only as a position_slots... no wait, they are NOT written anywhere
 *     structural; see --incumbents-report below. Matching 136 names to real `employees`
 *     rows needs a human (same name can map to zero, one or several real employees,
 *     and some names are flagged in review_flags.csv) so this script only *reports*
 *     unmatched/ambiguous names instead of guessing.
 *   - Does not set target_fte beyond the CSV's headcount_planned (default 1).
 *   - Does not assign photos (see org-chart.service.ts photo_url comment).
 */

import { PrismaClient } from '../generated/prisma/client.js';
import * as fs from 'node:fs';
import * as path from 'node:path';

interface PositionRow {
  [key: string]: string;
  view: string;
  page: string;
  position_id: string;
  title: string;
  level_band: string;
  department: string;
  headcount_planned: string;
  filled: string;
  vacant: string;
  reports_to: string;
  dotted_reports_to: string;
  box_color: string;
  x: string;
  y: string;
  review_note: string;
}

interface IncumbentRow {
  [key: string]: string;
  view: string;
  position_id: string;
  title: string;
  slot: string;
  employee_name: string;
  status: string;
}

function parseCsv<T extends Record<string, string>>(filePath: string): T[] {
  const raw = fs.readFileSync(filePath, 'utf-8');
  const lines = raw.split(/\r?\n/).filter((l) => l.length > 0);
  const header = splitCsvLine(lines[0]);
  return lines.slice(1).map((line) => {
    const cells = splitCsvLine(line);
    const row: Record<string, string> = {};
    header.forEach((key, i) => {
      row[key] = cells[i] ?? '';
    });
    return row as T;
  });
}

// Minimal RFC4180 splitter: handles quoted fields with embedded commas/quotes,
// which is all this CSV export needs (it has no embedded newlines inside fields).
function splitCsvLine(line: string): string[] {
  const out: string[] = [];
  let cur = '';
  let inQuotes = false;
  for (let i = 0; i < line.length; i++) {
    const c = line[i];
    if (inQuotes) {
      if (c === '"') {
        if (line[i + 1] === '"') {
          cur += '"';
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        cur += c;
      }
    } else if (c === '"') {
      inQuotes = true;
    } else if (c === ',') {
      out.push(cur);
      cur = '';
    } else {
      cur += c;
    }
  }
  out.push(cur);
  return out;
}

async function main() {
  const args = process.argv.slice(2);
  const companyCodeArg = args.find((a) => a.startsWith('--company-code='));
  const csvDirArg = args.find((a) => a.startsWith('--csv-dir='));
  const dryRun = args.includes('--dry-run');
  if (!companyCodeArg || !csvDirArg) {
    console.error(
      'Usage: npx tsx scripts/import-org-chart-csv.ts --company-code=<code> --csv-dir=<folder with positions.csv/incumbents.csv> [--dry-run]',
    );
    process.exit(1);
  }
  const companyCode = companyCodeArg.split('=')[1];

  const dataDir = path.resolve(csvDirArg.split('=').slice(1).join('='));
  const positionRows = parseCsv<PositionRow>(path.join(dataDir, 'positions.csv'));
  const incumbentRows = parseCsv<IncumbentRow>(path.join(dataDir, 'incumbents.csv'));
  console.log(`Loaded ${positionRows.length} position rows, ${incumbentRows.length} incumbent rows`);

  const prisma = new PrismaClient();
  try {
    const company = await prisma.companies.findUnique({ where: { code: companyCode } });
    if (!company) {
      console.error(
        `Company with code "${companyCode}" not found. Create it first (companies table), then re-run.`,
      );
      process.exit(1);
    }
    const companyId = company.id;

    // --- Step 1: ensure job_levels (company_id, name) ---
    const levelNames = [...new Set(positionRows.map((r) => r.level_band).filter(Boolean))];
    const levelIdByName = new Map<string, string>();
    for (const name of levelNames) {
      let level = await prisma.job_levels.findUnique({
        where: { company_id_name: { company_id: companyId, name } },
      });
      if (!level && !dryRun) {
        level = await prisma.job_levels.create({ data: { company_id: companyId, name } });
      }
      if (level) levelIdByName.set(name, level.id);
      console.log(`[job_level] ${name} -> ${level?.id ?? '(dry-run, would create)'}`);
    }

    // --- Step 2: ensure departments (company_id, name) — no unique constraint, so
    // find-or-create by name scoped to the company. ---
    const deptNames = [...new Set(positionRows.map((r) => r.department).filter(Boolean))];
    const deptIdByName = new Map<string, string>();
    for (const name of deptNames) {
      let dept = await prisma.departments.findFirst({ where: { company_id: companyId, name } });
      if (!dept && !dryRun) {
        dept = await prisma.departments.create({ data: { company_id: companyId, name } });
      }
      if (dept) deptIdByName.set(name, dept.id);
      console.log(`[department] ${name} -> ${dept?.id ?? '(dry-run, would create)'}`);
    }

    // --- Step 3: ensure positions (company_id, title) — one positions row per
    // distinct title, shared by every slot (box) that carries that title. ---
    const titles = [...new Set(positionRows.map((r) => r.title))];
    const positionIdByTitle = new Map<string, string>();
    for (const title of titles) {
      // Use the first row with this title to pick a representative department/level —
      // slots with the same title may have different departments across KTT sites in
      // the full export, but within SAMPALA-ALL each title maps to one department.
      const sample = positionRows.find((r) => r.title === title)!;
      let position = await prisma.positions.findFirst({ where: { company_id: companyId, title } });
      if (!position && !dryRun) {
        position = await prisma.positions.create({
          data: {
            company_id: companyId,
            title,
            department_id: deptIdByName.get(sample.department) ?? null,
            job_level_id: levelIdByName.get(sample.level_band) ?? null,
          },
        });
      }
      if (position) positionIdByTitle.set(title, position.id);
      console.log(`[position] ${title} -> ${position?.id ?? '(dry-run, would create)'}`);
    }

    // --- Step 4: ensure position_slots (company_id, code=CSV position_id) ---
    // Two passes: first create/update slots without parent links (parents may not
    // exist yet), then a second pass to set parent_slot_id / dotted_parent_slot_id
    // and position_slot_extra_parents once every slot id is known.
    const slotIdByCode = new Map<string, string>();
    for (const row of positionRows) {
      const positionId = positionIdByTitle.get(row.title);
      if (!positionId) continue;
      let slot = await prisma.position_slots.findFirst({
        where: { company_id: companyId, code: row.position_id },
      });
      const target_fte = row.headcount_planned ? Number(row.headcount_planned) : 1;
      const data = {
        company_id: companyId,
        code: row.position_id,
        position_id: positionId,
        department_id: deptIdByName.get(row.department) ?? null,
        target_fte,
      };
      if (!dryRun) {
        if (slot) {
          slot = await prisma.position_slots.update({ where: { id: slot.id }, data });
        } else {
          slot = await prisma.position_slots.create({ data });
        }
      }
      if (slot) slotIdByCode.set(row.position_id, slot.id);
      console.log(`[slot] ${row.position_id} (${row.title}) -> ${slot?.id ?? '(dry-run)'}`);
    }

    if (!dryRun) {
      // --- Step 5: wire up parent / dotted-parent / extra-parent links ---
      for (const row of positionRows) {
        const slotId = slotIdByCode.get(row.position_id);
        if (!slotId) continue;

        // reports_to can hold several ids separated by "|": first is the main
        // parent, the rest become extra parents (shared-box / multi-boss cases).
        const reportsToIds = row.reports_to.split('|').map((s) => s.trim()).filter(Boolean);
        const [mainParentCode, ...extraParentCodes] = reportsToIds;
        const parentSlotId = mainParentCode ? slotIdByCode.get(mainParentCode) ?? null : null;

        const dottedCode = row.dotted_reports_to.trim();
        const dottedParentSlotId = dottedCode ? slotIdByCode.get(dottedCode) ?? null : null;

        await prisma.position_slots.update({
          where: { id: slotId },
          data: { parent_slot_id: parentSlotId, dotted_parent_slot_id: dottedParentSlotId },
        });

        for (const extraCode of extraParentCodes) {
          const extraParentSlotId = slotIdByCode.get(extraCode);
          if (!extraParentSlotId) continue;
          await prisma.position_slot_extra_parents.upsert({
            where: {
              slot_id_parent_slot_id: { slot_id: slotId, parent_slot_id: extraParentSlotId },
            },
            update: {},
            create: { slot_id: slotId, parent_slot_id: extraParentSlotId },
          });
        }
      }
      console.log('Parent / dotted-parent / extra-parent links wired up.');
    }

    // --- Step 6: incumbent matching report (no writes) ---
    // Matching a CSV name to a real `employees` row is a human decision (duplicate
    // names, nicknames, multiple employees with the same display name), so this
    // script only reports what it would need to match, for a person to resolve.
    const unresolved: string[] = [];
    for (const inc of incumbentRows) {
      if (inc.status !== 'FILLED' || !inc.employee_name) continue;
      const matches = await prisma.employee_personal.findMany({
        where: { full_name: { equals: inc.employee_name, mode: 'insensitive' } },
      });
      if (matches.length !== 1) {
        unresolved.push(
          `${inc.position_id} (${inc.title}): "${inc.employee_name}" -> ${matches.length} match(es)`,
        );
      }
    }
    console.log(`\n--- Incumbent matching report (${incumbentRows.length} rows) ---`);
    console.log(`Unresolved (0 or >1 match): ${unresolved.length}`);
    unresolved.forEach((line) => console.log('  ' + line));
    console.log(
      'No employment_history rows were created. Resolve the list above, then write ' +
        'employment_history rows (employee_id, slot_id, valid_from) for each FILLED slot by hand ' +
        'or in a follow-up, reviewed script.',
    );

    if (dryRun) console.log('\n[dry-run] No changes were written.');
  } finally {
    await prisma.$disconnect();
  }
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});

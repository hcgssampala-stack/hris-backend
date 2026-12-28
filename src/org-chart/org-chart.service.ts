import {
  BadRequestException,
  ConflictException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';

import { PrismaService } from '../prisma/prisma.service.js';
import { UpdateOrgChartSlotDto } from './dto/update-org-chart-slot.dto.js';
import { CreateOrgChartSlotDto } from './dto/create-org-chart-slot.dto.js';

export interface OrgChartIncumbent {
  employee_id: string;
  full_name: string;
  photo_url: string | null;
}

export interface OrgChartNode {
  slot_id: string;
  code: string;
  position_id: string;
  title: string;
  job_level: string | null;
  department_id: string | null;
  department_name: string | null;
  company_id: string;
  status: string;
  target_fte: number;
  dotted_parent_slot_id: string | null;
  extra_parent_slot_ids: string[];
  incumbents: OrgChartIncumbent[];
  vacant: number;
  children: OrgChartNode[];
}

/**
 * Reads and edits the org chart from the data already modeled in position_slots /
 * employment_history (see docs: rancangan modul Org Chart MINERVA HRIS).
 *
 * No new "structure" table is introduced; a node here is one position_slots row, its
 * reporting line is parent_slot_id (+ dotted_parent_slot_id / position_slot_extra_parents
 * for the dotted line and shared-box cases), and its incumbents are the employees with a
 * currently-active employment_history row pointing at that slot.
 */
@Injectable()
export class OrgChartService {
  constructor(private readonly prisma: PrismaService) {}

  async getTree(params: {
    companyId: string;
    rootSlotId?: string;
    asOf?: Date;
  }): Promise<OrgChartNode[]> {
    const asOf = params.asOf ?? new Date();

    const [slots, extraParents, activeHistory] = await Promise.all([
      this.prisma.position_slots.findMany({
        where: {
          company_id: params.companyId,
          status: 'active',
        },
        include: {
          positions: {
            include: { job_levels: true },
          },
          departments: true,
        },
      }),
      this.prisma.position_slot_extra_parents.findMany({
        where: {
          slot: { company_id: params.companyId },
        },
      }),
      this.prisma.employment_history.findMany({
        where: {
          slot_id: { not: null },
          valid_from: { lte: asOf },
          OR: [{ valid_to: null }, { valid_to: { gte: asOf } }],
          employees_employment_history_employee_idToemployees: {
            company_id: params.companyId,
          },
        },
        include: {
          employees_employment_history_employee_idToemployees: {
            include: { employee_personal: true },
          },
        },
      }),
    ]);

    const incumbentsBySlot = new Map<string, OrgChartIncumbent[]>();
    for (const row of activeHistory) {
      if (!row.slot_id) continue;
      const employee =
        row.employees_employment_history_employee_idToemployees;
      const list = incumbentsBySlot.get(row.slot_id) ?? [];
      list.push({
        employee_id: employee.id,
        full_name: employee.employee_personal?.full_name ?? '(nama belum lengkap)',
        // Photo storage (employee_documents, doc_type='photo') is not yet wired into
        // this endpoint — see the design doc's "Foto karyawan" section. Left null so
        // the frontend falls back to an initials avatar, never a fabricated photo.
        photo_url: null,
      });
      incumbentsBySlot.set(row.slot_id, list);
    }

    const extraParentsBySlot = new Map<string, string[]>();
    for (const row of extraParents) {
      const list = extraParentsBySlot.get(row.slot_id) ?? [];
      list.push(row.parent_slot_id);
      extraParentsBySlot.set(row.slot_id, list);
    }

    const nodesById = new Map<string, OrgChartNode>();
    for (const slot of slots) {
      const incumbents = incumbentsBySlot.get(slot.id) ?? [];
      const targetFte = Number(slot.target_fte);
      nodesById.set(slot.id, {
        slot_id: slot.id,
        code: slot.code,
        position_id: slot.position_id,
        title: slot.positions.title,
        job_level: slot.positions.job_levels?.name ?? null,
        department_id: slot.department_id,
        department_name: slot.departments?.name ?? null,
        company_id: slot.company_id,
        status: slot.status,
        target_fte: targetFte,
        dotted_parent_slot_id: slot.dotted_parent_slot_id,
        extra_parent_slot_ids: extraParentsBySlot.get(slot.id) ?? [],
        incumbents,
        vacant: Math.max(0, Math.ceil(targetFte) - incumbents.length),
        children: [],
      });
    }

    const roots: OrgChartNode[] = [];
    for (const slot of slots) {
      const node = nodesById.get(slot.id)!;
      const parent = slot.parent_slot_id
        ? nodesById.get(slot.parent_slot_id)
        : undefined;
      if (parent) {
        parent.children.push(node);
      } else {
        roots.push(node);
      }
    }

    if (params.rootSlotId) {
      const root = nodesById.get(params.rootSlotId);
      return root ? [root] : [];
    }

    return roots;
  }

  async updateSlot(id: string, dto: UpdateOrgChartSlotDto) {
    const slot = await this.prisma.position_slots.findUnique({
      where: { id },
    });
    if (!slot) {
      throw new NotFoundException(`Slot ${id} tidak ditemukan`);
    }

    if (dto.parent_slot_id !== undefined && dto.parent_slot_id !== null) {
      await this.assertNoCycle(id, dto.parent_slot_id, slot.company_id);
    }
    if (
      dto.dotted_parent_slot_id !== undefined &&
      dto.dotted_parent_slot_id !== null
    ) {
      await this.assertNoCycle(
        id,
        dto.dotted_parent_slot_id,
        slot.company_id,
      );
    }

    // A second safety net beside the database's org_chart_prevent_cycle_trg trigger
    // (prisma/manual_migrations/03_org_chart.sql): this check also runs correctly
    // against a database where that migration has not been applied yet.
    return this.prisma.position_slots.update({
      where: { id },
      data: {
        parent_slot_id: dto.parent_slot_id,
        dotted_parent_slot_id: dto.dotted_parent_slot_id,
        department_id: dto.department_id,
        status: dto.status,
        is_controlled: dto.is_controlled,
      },
    });
  }

  async createSlot(dto: CreateOrgChartSlotDto) {
    if (dto.parent_slot_id) {
      const parent = await this.prisma.position_slots.findUnique({
        where: { id: dto.parent_slot_id },
      });
      if (!parent || parent.company_id !== dto.company_id) {
        throw new BadRequestException(
          'parent_slot_id harus slot yang ada di perusahaan yang sama',
        );
      }
    }

    return this.prisma.position_slots.create({
      data: {
        company_id: dto.company_id,
        position_id: dto.position_id,
        code: dto.code,
        parent_slot_id: dto.parent_slot_id ?? null,
        department_id: dto.department_id ?? null,
      },
    });
  }

  async deactivateSlot(id: string) {
    const slot = await this.prisma.position_slots.findUnique({
      where: { id },
    });
    if (!slot) {
      throw new NotFoundException(`Slot ${id} tidak ditemukan`);
    }

    const children = await this.prisma.position_slots.count({
      where: { parent_slot_id: id, status: 'active' },
    });
    if (children > 0) {
      throw new ConflictException(
        'Pindahkan atau nonaktifkan dulu slot yang melapor ke slot ini',
      );
    }

    // Soft delete: valid_to is set, the row is kept for history and audit, never hard-deleted.
    return this.prisma.position_slots.update({
      where: { id },
      data: {
        status: 'inactive',
        valid_to: new Date(),
      },
    });
  }

  /**
   * Walks parent_slot_id up from candidateParentId and refuses if it ever reaches slotId,
   * which would make slotId its own (indirect) boss. Mirrors the DB trigger in
   * 03_org_chart.sql so the API gives a clear 400/409 instead of surfacing a raw SQL error.
   */
  private async assertNoCycle(
    slotId: string,
    candidateParentId: string,
    companyId: string,
  ) {
    if (candidateParentId === slotId) {
      throw new ConflictException('Slot tidak bisa menjadi atasan dirinya sendiri');
    }

    let currentId: string | null = candidateParentId;
    let depth = 0;
    while (currentId && depth < 1000) {
      const current: { id: string; parent_slot_id: string | null; company_id: string } | null =
        await this.prisma.position_slots.findUnique({
        where: { id: currentId },
        select: { id: true, parent_slot_id: true, company_id: true },
      });
      if (!current || current.company_id !== companyId) {
        throw new BadRequestException(
          'Atasan yang dipilih harus slot yang ada di perusahaan yang sama',
        );
      }
      if (current.id === slotId) {
        throw new ConflictException(
          'Perubahan ini membuat siklus pada garis lapor (atasan tidak boleh lingkar balik)',
        );
      }
      currentId = current.parent_slot_id;
      depth += 1;
    }
  }
}

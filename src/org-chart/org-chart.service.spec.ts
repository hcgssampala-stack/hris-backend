import { Test } from '@nestjs/testing';
import { ConflictException, NotFoundException } from '@nestjs/common';
import { describe, it, expect, vi, beforeEach } from 'vitest';

import { OrgChartService } from './org-chart.service.js';
import { PrismaService } from '../prisma/prisma.service.js';

describe('OrgChartService', () => {
  let service: OrgChartService;
  let prisma: {
    position_slots: {
      findUnique: ReturnType<typeof vi.fn>;
      update: ReturnType<typeof vi.fn>;
      count: ReturnType<typeof vi.fn>;
    };
  };

  beforeEach(async () => {
    prisma = {
      position_slots: {
        findUnique: vi.fn(),
        update: vi.fn(),
        count: vi.fn(),
      },
    };

    const module = await Test.createTestingModule({
      providers: [
        OrgChartService,
        { provide: PrismaService, useValue: prisma },
      ],
    }).compile();

    service = module.get(OrgChartService);
  });

  it('should be defined', () => {
    expect(service).toBeDefined();
  });

  describe('updateSlot', () => {
    it('refuses to make a slot its own direct parent', async () => {
      prisma.position_slots.findUnique.mockResolvedValueOnce({
        id: 'slot-1',
        company_id: 'company-1',
      });

      await expect(
        service.updateSlot('slot-1', { parent_slot_id: 'slot-1' }),
      ).rejects.toThrow(ConflictException);

      expect(prisma.position_slots.update).not.toHaveBeenCalled();
    });

    it('refuses an indirect cycle in the reporting chain', async () => {
      // slot-1 is being told to report to slot-3, but slot-3 already (indirectly)
      // reports to slot-1: slot-3 -> slot-2 -> slot-1.
      prisma.position_slots.findUnique
        .mockResolvedValueOnce({ id: 'slot-1', company_id: 'company-1' }) // the slot being updated
        .mockResolvedValueOnce({
          id: 'slot-3',
          parent_slot_id: 'slot-2',
          company_id: 'company-1',
        })
        .mockResolvedValueOnce({
          id: 'slot-2',
          parent_slot_id: 'slot-1',
          company_id: 'company-1',
        })
        .mockResolvedValueOnce({
          id: 'slot-1',
          parent_slot_id: null,
          company_id: 'company-1',
        });

      await expect(
        service.updateSlot('slot-1', { parent_slot_id: 'slot-3' }),
      ).rejects.toThrow(ConflictException);

      expect(prisma.position_slots.update).not.toHaveBeenCalled();
    });

    it('allows a valid parent change with no cycle', async () => {
      prisma.position_slots.findUnique
        .mockResolvedValueOnce({ id: 'slot-1', company_id: 'company-1' })
        .mockResolvedValueOnce({
          id: 'slot-9',
          parent_slot_id: null,
          company_id: 'company-1',
        });
      prisma.position_slots.update.mockResolvedValueOnce({
        id: 'slot-1',
        parent_slot_id: 'slot-9',
      });

      const result = await service.updateSlot('slot-1', {
        parent_slot_id: 'slot-9',
      });

      expect(result).toEqual({ id: 'slot-1', parent_slot_id: 'slot-9' });
      expect(prisma.position_slots.update).toHaveBeenCalledWith(
        expect.objectContaining({ where: { id: 'slot-1' } }),
      );
    });

    it('throws NotFoundException when the slot does not exist', async () => {
      prisma.position_slots.findUnique.mockResolvedValueOnce(null);

      await expect(
        service.updateSlot('missing-slot', { status: 'inactive' }),
      ).rejects.toThrow(NotFoundException);
    });
  });

  describe('deactivateSlot', () => {
    it('refuses to deactivate a slot that still has active reports', async () => {
      prisma.position_slots.findUnique.mockResolvedValueOnce({
        id: 'slot-1',
        company_id: 'company-1',
      });
      prisma.position_slots.count.mockResolvedValueOnce(2);

      await expect(service.deactivateSlot('slot-1')).rejects.toThrow(
        ConflictException,
      );
      expect(prisma.position_slots.update).not.toHaveBeenCalled();
    });

    it('soft-deletes a slot with no active reports', async () => {
      prisma.position_slots.findUnique.mockResolvedValueOnce({
        id: 'slot-1',
        company_id: 'company-1',
      });
      prisma.position_slots.count.mockResolvedValueOnce(0);
      prisma.position_slots.update.mockResolvedValueOnce({
        id: 'slot-1',
        status: 'inactive',
      });

      const result = await service.deactivateSlot('slot-1');

      expect(result).toEqual({ id: 'slot-1', status: 'inactive' });
      expect(prisma.position_slots.update).toHaveBeenCalledWith(
        expect.objectContaining({
          where: { id: 'slot-1' },
          data: expect.objectContaining({ status: 'inactive' }),
        }),
      );
    });
  });
});

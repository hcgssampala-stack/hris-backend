import {
  Body,
  Controller,
  Delete,
  Get,
  Param,
  Patch,
  Post,
  Query,
  UseGuards,
} from '@nestjs/common';

import { JwtAuthGuard } from '../auth/jwt-auth.guard.js';
import { RolesGuard } from '../auth/roles.guard.js';
import { Roles } from '../auth/roles.decorator.js';

import { OrgChartService } from './org-chart.service.js';
import { GetOrgChartQueryDto } from './dto/get-org-chart.dto.js';
import { UpdateOrgChartSlotDto } from './dto/update-org-chart-slot.dto.js';
import { CreateOrgChartSlotDto } from './dto/create-org-chart-slot.dto.js';

@UseGuards(JwtAuthGuard)
@Controller('org-chart')
export class OrgChartController {
  constructor(private readonly orgChartService: OrgChartService) {}

  @Get()
  getTree(@Query() query: GetOrgChartQueryDto) {
    return this.orgChartService.getTree({
      companyId: query.company_id,
      rootSlotId: query.root_slot_id,
    });
  }

  @UseGuards(RolesGuard)
  @Roles('HR Admin')
  @Patch('slots/:id')
  updateSlot(
    @Param('id') id: string,
    @Body() dto: UpdateOrgChartSlotDto,
  ) {
    return this.orgChartService.updateSlot(id, dto);
  }

  @UseGuards(RolesGuard)
  @Roles('HR Admin')
  @Post('slots')
  createSlot(@Body() dto: CreateOrgChartSlotDto) {
    return this.orgChartService.createSlot(dto);
  }

  @UseGuards(RolesGuard)
  @Roles('HR Admin')
  @Delete('slots/:id')
  deactivateSlot(@Param('id') id: string) {
    return this.orgChartService.deactivateSlot(id);
  }
}

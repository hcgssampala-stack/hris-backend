import { Module } from '@nestjs/common';

import { PrismaModule } from '../prisma/prisma.module.js';
import { OrgChartController } from './org-chart.controller.js';
import { OrgChartService } from './org-chart.service.js';

@Module({
  imports: [PrismaModule],
  controllers: [OrgChartController],
  providers: [OrgChartService],
  exports: [OrgChartService],
})
export class OrgChartModule {}

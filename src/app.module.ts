import { Module } from '@nestjs/common';

import { AppController } from './app.controller.js';
import { AppService } from './app.service.js';

import { PrismaModule } from './prisma/prisma.module.js';
import { OrgChartModule } from './org-chart/org-chart.module.js';
import { EmployeesModule } from './employees/employees.module.js';
import { CompaniesModule } from './companies/companies.module.js';
import { DepartmentsModule } from './departments/departments.module.js';
import { PositionsModule } from './positions/positions.module.js';
import { GradesModule } from './grades/grades.module.js';
import { DashboardModule } from './dashboard/dashboard.module.js';
import { AuthModule } from './auth/auth.module.js';

@Module({
  imports: [
    PrismaModule,
    OrgChartModule,
    EmployeesModule,
    CompaniesModule,
    DepartmentsModule,
    PositionsModule,
    GradesModule,
    DashboardModule,
    AuthModule,
  ],
  controllers: [AppController],
  providers: [AppService],
})
export class AppModule {}
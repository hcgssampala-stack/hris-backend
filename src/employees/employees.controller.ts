import { Controller, Get, Param } from '@nestjs/common';
import { EmployeesService } from './employees.service.js';
import { Controller, Get, Param, Query } from '@nestjs/common';

@Controller('employees')
export class EmployeesController {
  constructor(
    private readonly employeesService: EmployeesService,
  ) {}

  @Get()
  findAll() {
    return this.employeesService.findAll();
  }

  @Get('db')
  testDatabase() {
    return this.employeesService.testDatabase();
  }

  @Get('prisma')
  testPrisma() {
    return this.employeesService.testPrisma();
  }

  @Get('departments')
  getDepartments() {
    return [
      { code: 'IT', name: 'Information Technology' },
      { code: 'HR', name: 'Human Resources' },
      { code: 'FIN', name: 'Finance' },
    ];
  }

  @Get('positions')
  getPositions() {
    return [
      { code: 'DEV', name: 'Software Developer' },
      { code: 'HRM', name: 'HR Manager' },
      { code: 'ACC', name: 'Accountant' },
    ];
  }

  @Get('companies')
  getCompanies() {
    return [
      { code: 'SMP', name: 'PT Sampala Group' },
      { code: 'SMP-MN', name: 'Sampala Mining' },
    ];
  }

  @Get(':id/profile')
  getEmployeeProfile(@Param('id') id: string) {
    return {
      id,
      personal: {
        full_name: 'Andi Pratama',
        gender: 'Male',
        birth_date: '1990-01-01',
      },
      employment: {
        employee_no: 'EMP001',
        company: 'PT Sampala Group',
        department: 'IT',
        position: 'Software Developer',
        status: 'ACTIVE',
      },
    };
  }
@Get('search')
search(@Query('q') q: string) {
  return this.employeesService.search(q ?? '');
}
  @Get(':id')
  getEmployee(@Param('id') id: string) {
    return {
      id,
      employee_no: 'EMP001',
      full_name: 'Andi Pratama',
      department: 'IT',
      position: 'Software Developer',
      company: 'PT Sampala Group',
      status: 'ACTIVE',
    };
  }
}
import {
  Controller,
  Get,
  Post,
  Put,
  Patch,
  Param,
  Query,
  Body,
} from '@nestjs/common';
import { EmployeesService } from './employees.service.js';
import { CreateEmployeeDto } from './dto/create-employee.dto.js';

@Controller('employees')
export class EmployeesController {
  constructor(
    private readonly employeesService: EmployeesService,
  ) {}

  @Get()
  findAll() {
    return this.employeesService.findAll();
  }

  @Post()
createEmployee(
  @Body() createEmployeeDto: CreateEmployeeDto,
) {
  return {
    message: 'Employee created successfully',
    data: createEmployeeDto,
  };
}

@Put(':id')
updateEmployee(
  @Param('id') id: string,
  @Body() body: any,
) {
  return {
    message: 'Employee updated successfully',
    id,
    data: body,
  };
}

@Patch(':id/deactivate')
deactivateEmployee(@Param('id') id: string) {
  return {
    id,
    status: 'INACTIVE',
    message: 'Employee deactivated',
  };
}

  @Get('db')
  testDatabase() {
    return this.employeesService.testDatabase();
  }

  @Get('prisma')
  testPrisma() {
    return this.employeesService.testPrisma();
  }

  @Get('search')
  search(@Query('q') q: string) {
    return this.employeesService.search(q ?? '');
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
@Get(':id/employment')
getEmployment(@Param('id') id: string) {
  return {
    id,
    employee_no: 'EMP001',
    company: 'PT Sampala Group',
    department: 'IT',
    position: 'Software Developer',
    grade: 'G02',
    employment_status: 'Permanent',
    join_date: '2020-01-01',
    work_location: 'Head Office',
  };
}
@Get(':id/contact')
getContact(@Param('id') id: string) {
  return {
    id,
    email: 'andi.pratama@sampala.com',
    mobile_phone: '081234567890',
    emergency_contact: '081298765432',
    address: 'Balikpapan',
  };
}
@Get(':id/documents')
getDocuments(@Param('id') id: string) {
  return {
    id,
    documents: [
      'KTP',
      'NPWP',
      'BPJS',
      'KK',
      'IJAZAH',
    ],
  };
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
import { Injectable } from '@nestjs/common';

@Injectable()
export class EmployeesService {
  findAll() {
    return [
      {
        employee_no: 'EMP001',
        full_name: 'Andi Pratama',
        department: 'IT',
      },
      {
        employee_no: 'EMP002',
        full_name: 'Budi Santoso',
        department: 'HR',
      },
    ];
  }
}
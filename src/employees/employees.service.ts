import { Injectable } from '@nestjs/common';

@Injectable()
export class EmployeesService {
  findAll() {
    return [
      // data employee mock
    ];
  }

  testDatabase() {
    return {
      message: 'Database connection ready',
    };
  }
}
      {
        id: '1',
        employee_no: 'EMP001',
        full_name: 'Andi Pratama',
        department: 'IT',
        position: 'Software Developer',
        status: 'ACTIVE',
      },
      {
        id: '2',
        employee_no: 'EMP002',
        full_name: 'Budi Santoso',
        department: 'HR',
        position: 'HR Manager',
        status: 'ACTIVE',
      },
      {
        id: '3',
        employee_no: 'EMP003',
        full_name: 'Rina Wijaya',
        department: 'Finance',
        position: 'Accountant',
        status: 'ACTIVE',
      },
    ];
  }
}
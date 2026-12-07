import { Injectable } from '@nestjs/common';

@Injectable()
export class DepartmentsService {
  findAll() {
    return [
      {
        id: '1',
        code: 'IT',
        name: 'Information Technology',
        company: 'PT Sampala Group',
      },
      {
        id: '2',
        code: 'HR',
        name: 'Human Resources',
        company: 'PT Sampala Group',
      },
      {
        id: '3',
        code: 'FIN',
        name: 'Finance',
        company: 'PT Sampala Group',
      },
    ];
  }
}
import { Injectable } from '@nestjs/common';

@Injectable()
export class PositionsService {
  findAll() {
    return [
      {
        id: '1',
        code: 'DEV',
        name: 'Software Developer',
        department: 'Information Technology',
        grade: 'G02',
      },
      {
        id: '2',
        code: 'HRM',
        name: 'HR Manager',
        department: 'Human Resources',
        grade: 'G04',
      },
      {
        id: '3',
        code: 'ACC',
        name: 'Accountant',
        department: 'Finance',
        grade: 'G02',
      },
    ];
  }
}
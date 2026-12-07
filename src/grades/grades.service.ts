import { Injectable } from '@nestjs/common';

@Injectable()
export class GradesService {
  findAll() {
    return [
      {
        id: '1',
        code: 'G01',
        name: 'Staff',
        level: 1,
      },
      {
        id: '2',
        code: 'G02',
        name: 'Senior Staff',
        level: 2,
      },
      {
        id: '3',
        code: 'G03',
        name: 'Supervisor',
        level: 3,
      },
      {
        id: '4',
        code: 'G04',
        name: 'Manager',
        level: 4,
      },
    ];
  }
}
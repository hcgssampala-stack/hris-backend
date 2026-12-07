import { Injectable } from '@nestjs/common';

@Injectable()
export class CompaniesService {
  findAll() {
    return [
      {
        id: '1',
        code: 'SMP',
        name: 'PT Sampala Group',
      },
      {
        id: '2',
        code: 'SMP-MN',
        name: 'Sampala Mining',
      },
    ];
  }
}
import { Injectable } from '@nestjs/common';

@Injectable()
export class DashboardService {
  headcount() {
    return {
      totalEmployees: 3,
      activeEmployees: 3,
      companies: 2,
      departments: 3,
      positions: 3,
      grades: 4,
    };
  }
}
import { Injectable } from '@nestjs/common';

@Injectable()
export class EmployeesService {
  findAll() {
    return {
      message: 'Employees Service Running',
    };
  }
}
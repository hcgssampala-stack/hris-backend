import { Injectable } from '@nestjs/common';
import { PrismaService } from '../prisma/prisma.service.js';

@Injectable()
export class EmployeesService {
  constructor(
    private readonly prisma: PrismaService,
  ) {}

  /**
   * Endpoint utama:
   * GET /employees
   *
   * Mengambil data langsung dari PostgreSQL
   */
  async findAll() {
    try {
      const result = await this.prisma.$queryRaw`
        SELECT
          id,
          employee_no,
          company_id,
          status
        FROM employees
        LIMIT 20
      `;

      return result;
    } catch (error) {
      return {
        error:
          error instanceof Error
            ? error.message
            : String(error),
      };
    }
  }

  /**
   * Endpoint:
   * GET /employees/db
   */
  testDatabase() {
    return {
      message: 'Database connection ready',
    };
  }

  /**
   * Endpoint:
   * GET /employees/prisma
   */
  testPrisma() {
    return {
      status: 'Prisma Connected',
    };
  }

  /**
   * Endpoint:
   * GET /employees/db-employees
   */
  async getEmployeesFromDb() {
    try {
      const result = await this.prisma.$queryRaw`
        SELECT
          id,
          employee_no,
          company_id,
          status
        FROM employees
        LIMIT 5
      `;

      return result;
    } catch (error) {
      return {
        error:
          error instanceof Error
            ? error.message
            : String(error),
      };
    }
  }
}
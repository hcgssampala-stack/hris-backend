@Injectable()
export class EmployeesService {

  constructor(
    private readonly prisma: PrismaService,
  ) {}

  findAll() {
    return [
      {
        id: '1',
        employee_no: 'EMP001',
        full_name: 'Andi Pratama',
        department: 'IT',
        position: 'Software Developer',
        status: 'ACTIVE',
      },
    ];
  }

  testDatabase() {
    return {
      message: 'Database connection ready',
    };
  }
}
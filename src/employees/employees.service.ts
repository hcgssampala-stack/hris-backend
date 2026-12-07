search(keyword: string) {
  const employees = [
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

  return employees.filter(
    (employee) =>
      employee.full_name
        .toLowerCase()
        .includes(keyword.toLowerCase()) ||
      employee.employee_no
        .toLowerCase()
        .includes(keyword.toLowerCase()),
  );
}
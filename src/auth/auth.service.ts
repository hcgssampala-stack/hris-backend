login() {
  const payload = {
    sub: 1,
    username: 'hr.admin',
    role: 'HR Admin',
  };

  return {
    access_token:
      this.jwtService.sign(payload),
  };
}
import { Injectable } from '@nestjs/common';

@Injectable()
export class AuthService {
  login() {
    return {
      access_token: 'sample-jwt-token',
      token_type: 'Bearer',
    };
  }

  profile() {
    return {
      username: 'hr.admin',
      role: 'HR Admin',
    };
  }
}
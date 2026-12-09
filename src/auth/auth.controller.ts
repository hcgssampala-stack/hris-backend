import {
  Controller,
  Get,
  Post,
  Request,
  UseGuards,
} from '@nestjs/common';

import { AuthService } from './auth.service.js';
import { JwtAuthGuard } from './jwt-auth.guard.js';
import { Roles } from './roles.decorator.js';
import { RolesGuard } from './roles.guard.js';

@Controller('auth')
export class AuthController {
  constructor(
    private readonly authService: AuthService,
  ) {}

  @Post('login')
  login() {
    return this.authService.login();
  }

  @UseGuards(JwtAuthGuard)
  @Get('profile')
  profile(@Request() req: any) {
    return req.user;
  }

  @UseGuards(
    JwtAuthGuard,
    RolesGuard,
  )
  @Roles('HR Admin')
  @Get('admin')
  adminOnly() {
    return {
      message: 'Welcome HR Admin',
      role: 'HR Admin',
      module: 'Employee Central Administration',
    };
  }
}
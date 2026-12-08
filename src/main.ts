import { NestFactory } from '@nestjs/core';
import { ValidationPipe } from '@nestjs/common';
import { SwaggerModule, DocumentBuilder } from '@nestjs/swagger';

import { AppModule } from './app.module.js';
import { HttpExceptionFilter }
from './common/http-exception.filter.js';

async function bootstrap() {
  const app = await NestFactory.create(AppModule);

  app.useGlobalPipes(
  new ValidationPipe(),
);

app.useGlobalFilters(
  new HttpExceptionFilter(),
);

  const config = new DocumentBuilder()
    .setTitle('ERP HRIS API')
    .setDescription('Employee Central API Documentation')
    .setVersion('1.1')
    .build();

  const document = SwaggerModule.createDocument(
    app,
    config,
  );

  SwaggerModule.setup('api', app, document);

  await app.listen(3001);

  console.log(
    'Swagger URL: http://localhost:3001/api',
  );
}

bootstrap();
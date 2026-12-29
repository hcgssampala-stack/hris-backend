import { IsOptional, IsUUID } from 'class-validator';

export class GetOrgChartQueryDto {
  @IsUUID()
  company_id: string;

  @IsOptional()
  @IsUUID()
  root_slot_id?: string;
}

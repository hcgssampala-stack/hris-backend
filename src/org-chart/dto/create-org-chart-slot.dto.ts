import {
  IsNotEmpty,
  IsOptional,
  IsString,
  IsUUID,
} from 'class-validator';

export class CreateOrgChartSlotDto {
  @IsUUID()
  @IsNotEmpty()
  company_id: string;

  @IsUUID()
  @IsNotEmpty()
  position_id: string;

  @IsString()
  @IsNotEmpty()
  code: string;

  @IsOptional()
  @IsUUID()
  parent_slot_id?: string | null;

  @IsOptional()
  @IsUUID()
  department_id?: string | null;
}

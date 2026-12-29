import {
  IsBoolean,
  IsOptional,
  IsString,
  IsUUID,
} from 'class-validator';

export class UpdateOrgChartSlotDto {
  @IsOptional()
  @IsUUID()
  parent_slot_id?: string | null;

  @IsOptional()
  @IsUUID()
  dotted_parent_slot_id?: string | null;

  @IsOptional()
  @IsUUID()
  department_id?: string | null;

  @IsOptional()
  @IsString()
  status?: string;

  @IsOptional()
  @IsBoolean()
  is_controlled?: boolean;
}

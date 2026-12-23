import { DatePicker } from 'antd';
import type { Dayjs } from 'dayjs';

interface DateTimePickerProps {
  value: Dayjs | null;
  onChange: (next: Dayjs | null) => void;
  showTime?: boolean;
  format?: string;
  placeholder?: string;
  disabled?: boolean;
  allowClear?: boolean;
  maxDate?: Dayjs;
  id?: string;
  'aria-label'?: string;
  'aria-describedby'?: string;
}

export default function DateTimePicker({
  value,
  onChange,
  showTime = true,
  format = 'YYYY-MM-DD HH:mm:ss',
  placeholder = '',
  disabled = false,
  allowClear = true,
  maxDate,
  id,
  'aria-label': ariaLabel,
  'aria-describedby': ariaDescribedBy,
}: DateTimePickerProps) {
  const commitChange = (next: Dayjs | null) => {
    if (next && maxDate && next.isAfter(maxDate)) return;
    onChange(next);
  };

  return (
    <DatePicker
      value={value}
      onChange={(next) => commitChange(next || null)}
      onCalendarChange={(next) => commitChange((Array.isArray(next) ? next[0] : next) || null)}
      showTime={showTime ? { format: 'HH:mm:ss' } : false}
      needConfirm={false}
      format={format}
      placeholder={placeholder}
      disabled={disabled}
      allowClear={allowClear}
      maxDate={maxDate}
      id={id}
      aria-label={ariaLabel}
      aria-describedby={ariaDescribedBy}
      style={{ width: '100%' }}
    />
  );
}

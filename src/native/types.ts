export type Lang = 'fr' | 'en';
export type Values = Record<string, string>;
export interface Field {
  id: string;
  label: string;
  type: 'number' | 'toggle' | 'select' | 'text';
  value: string;
  min?: number;
  max?: number;
  choices?: { id: string; name: string }[];
  scoresByCategory?: Record<string, readonly number[]>;
}
export interface Action {
  id: string;
  label: string;
  fields: Field[];
}

import { IconName } from './icon';

export type Tone = 'primary' | 'info' | 'warning' | 'category' | 'neutral';

export interface CategoryStyle {
  readonly icon: IconName;
  readonly tone: Tone;
}

const BY_SLUG: Readonly<Record<string, CategoryStyle>> = {
  agua: { icon: 'water', tone: 'info' },
  luz: { icon: 'bulb', tone: 'warning' },
  ascensores: { icon: 'elevator', tone: 'primary' },
  ruido: { icon: 'volume', tone: 'category' },
  seguridad: { icon: 'shield', tone: 'neutral' },
  'areas-comunes': { icon: 'park', tone: 'primary' },
  limpieza: { icon: 'broom', tone: 'neutral' },
};

const FALLBACK: CategoryStyle = { icon: 'tag', tone: 'neutral' };

/** Icon and tone for a category slug; unknown slugs get a neutral generic style. */
export function categoryStyle(slug: string): CategoryStyle {
  return BY_SLUG[slug] ?? FALLBACK;
}

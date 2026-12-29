import thresholds from './coverage-thresholds.json' with { type: 'json' };
import { defineConfig } from 'vitest/config';

export default defineConfig({
  test: {
    include: ['tests/unit/**/*.test.ts'],
    environment: 'node',
    pool: 'threads',
    coverage: {
      provider: 'v8',
      thresholds,
      include: ['src/**/*.{ts,js}'],
      reportsDirectory: 'coverage/unit',
      reporter: ['text', 'json', 'json-summary', 'html', 'lcov'],
    },
  },
});

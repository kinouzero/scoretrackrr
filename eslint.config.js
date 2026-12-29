import js from '@eslint/js';
import prettier from 'eslint-config-prettier';
import globals from 'globals';
import ts from 'typescript-eslint';

export default ts.config(
  {
    ignores: [
      'build/**',
      'build-ios/**',
      'dist/**',
      'ios/**',
      'android/**',
      'coverage/**',
      'node_modules/**',
      'src/lib/domain/engine/validators.generated.js',
    ],
  },
  js.configs.recommended,
  ...ts.configs.recommended,
  prettier,
  {
    languageOptions: { globals: { ...globals.browser, ...globals.node } },
  },
  {
    files: ['src/lib/domain/**/*.ts'],
    rules: {
      'no-eval': 'error',
      'no-new-func': 'error',
      'no-implied-eval': 'error',
      'no-restricted-syntax': [
        'error',
        {
          selector: 'ImportExpression',
          message: 'Domain modules must use static imports from trusted source code.',
        },
      ],
      'no-restricted-imports': [
        'error',
        {
          patterns: ['dexie', '#lib/storage/*', '#lib/application/*', 'node:*'],
        },
      ],
      'no-restricted-globals': [
        'error',
        'window',
        'document',
        'navigator',
        'indexedDB',
        'localStorage',
        'sessionStorage',
        'fetch',
        'WebSocket',
        'RTCPeerConnection',
      ],
    },
  },
);

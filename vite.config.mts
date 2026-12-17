const generatedPaths = [
  "**/.next/**",
  "**/dist/**",
  "**/lib/**",
  "**/node_modules/**",
  "**/out/**",
];

export default {
  fmt: {
    ignorePatterns: [...generatedPaths, "**/firebase/generated/**"],
  },
  lint: {
    ignorePatterns: generatedPaths,
  },
};

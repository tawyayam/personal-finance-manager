import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  // Keep the development indicator clear of the mobile navigation.
  devIndicators: { position: "top-left" },
  experimental: {
    agentFeedback: true,
  },
  turbopack: {
    rules: {
      "*.css": {
        loaders: ["@tailwindcss/turbopack"],
        as: "*.css",
      },
    },
  },
};

export default nextConfig;

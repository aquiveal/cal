import { beforeEach, describe, expect, it, vi } from "vitest";

const { mockPrisma, mockShouldEnableApp, mockAppStoreMetadata } = vi.hoisted(() => ({
  mockPrisma: {
    app: {
      findMany: vi.fn(),
      create: vi.fn(),
      update: vi.fn(),
    },
    credential: {
      updateMany: vi.fn(),
    },
    $disconnect: vi.fn(),
  },
  mockShouldEnableApp: vi.fn(),
  mockAppStoreMetadata: {
    customapp: {
      slug: "custom-app",
      dirName: "customapp",
      categories: ["automation"],
      type: "custom_app_automation",
      isTemplate: false,
    },
  },
}));

vi.mock("@calcom/prisma", () => ({ default: mockPrisma }));
vi.mock("@calcom/app-store/_utils/validateAppKeys", () => ({
  shouldEnableApp: mockShouldEnableApp,
}));
vi.mock("@calcom/app-store/appStoreMetaData", () => ({
  appStoreMetadata: mockAppStoreMetadata,
}));

import type { ExistingAppRecord } from "../seed-app-store";
import main, { hasAppChanged } from "../seed-app-store";

describe("scripts/seed-app-store", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mockShouldEnableApp.mockReturnValue(true);
  });

  describe("hasAppChanged", () => {
    const base: ExistingAppRecord = {
      slug: "custom-app",
      dirName: "customapp",
      categories: ["automation"],
      enabled: true,
      keys: null,
    };

    it("returns false when all fields match", () => {
      expect(
        hasAppChanged(base, {
          slug: "custom-app",
          dirName: "customapp",
          categories: ["automation"],
          enabled: true,
        })
      ).toBe(false);
    });

    it("returns true when enabled changes", () => {
      expect(
        hasAppChanged(base, {
          slug: "custom-app",
          dirName: "customapp",
          categories: ["automation"],
          enabled: false,
        })
      ).toBe(true);
    });

    it("returns true when slug changes", () => {
      expect(
        hasAppChanged(base, {
          slug: "renamed-app",
          dirName: "customapp",
          categories: ["automation"],
          enabled: true,
        })
      ).toBe(true);
    });

    it("returns true when keys differ", () => {
      expect(
        hasAppChanged(base, {
          slug: "custom-app",
          dirName: "customapp",
          categories: ["automation"],
          enabled: true,
          keys: { client_id: "abc" },
        })
      ).toBe(true);
    });
  });

  describe("main", () => {
    it("skips writes for unchanged existing apps and creates missing ones", async () => {
      mockPrisma.app.findMany.mockResolvedValue([
        {
          slug: "custom-app",
          dirName: "customapp",
          categories: ["automation"],
          enabled: true,
          keys: null,
        },
        {
          slug: "apple-calendar",
          dirName: "applecalendar",
          categories: ["calendar"],
          enabled: true,
          keys: null,
        },
        {
          slug: "caldav-calendar",
          dirName: "caldavcalendar",
          categories: ["calendar"],
          enabled: true,
          keys: null,
        },
        {
          slug: "jitsi",
          dirName: "jitsivideo",
          categories: ["conferencing"],
          enabled: true,
          keys: null,
        },
        {
          slug: "wipe-my-cal",
          dirName: "wipemycalother",
          categories: ["automation"],
          enabled: true,
          keys: null,
        },
      ]);

      await main();

      expect(mockPrisma.app.findMany).toHaveBeenCalledWith({
        select: {
          slug: true,
          dirName: true,
          categories: true,
          enabled: true,
          keys: true,
        },
      });
      // Only "make" is missing from existingApps, so only it should be created
      expect(mockPrisma.app.create).toHaveBeenCalledTimes(1);
      expect(mockPrisma.app.create).toHaveBeenCalledWith(
        expect.objectContaining({
          data: expect.objectContaining({ slug: "make", dirName: "make" }),
        })
      );
      expect(mockPrisma.app.update).not.toHaveBeenCalled();
      expect(mockPrisma.credential.updateMany).toHaveBeenCalledTimes(1);
    });

    it("updates an app matched by dirName when slug is renamed", async () => {
      mockPrisma.app.findMany.mockResolvedValue([
        {
          slug: "old-custom-slug",
          dirName: "customapp",
          categories: ["automation"],
          enabled: true,
          keys: null,
        },
      ]);

      await main();

      expect(mockPrisma.app.update).toHaveBeenCalledWith({
        where: { slug: "old-custom-slug" },
        data: {
          slug: "custom-app",
          dirName: "customapp",
          categories: ["automation"],
          enabled: true,
        },
      });
    });

    it("isolates errors per app without aborting remaining seeds", async () => {
      mockPrisma.app.findMany.mockResolvedValue([]);
      mockPrisma.app.create.mockRejectedValueOnce(new Error("DB boom"));

      await expect(main()).resolves.toBeUndefined();
      expect(mockPrisma.app.create.mock.calls.length).toBeGreaterThan(1);
    });
  });
});

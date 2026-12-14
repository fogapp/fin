import { describe, it, expect } from "vitest";
import { fitScale, niceStep, scaleTickFormat } from "./common";

describe("niceStep", () => {
  it("rounds up to 1, 2, 2.5 or 5 times a power of ten", () => {
    expect(niceStep(0.7)).toBe(1);
    expect(niceStep(13)).toBe(20);
    expect(niceStep(22)).toBe(25);
    expect(niceStep(3_100)).toBe(5_000);
    expect(niceStep(7_000)).toBe(10_000);
  });
});

describe("fitScale", () => {
  it("frames a level that drifts on its own range, not on zero", () => {
    const scale = fitScale([1_180_000, 1_240_000, 1_215_000])!;
    expect(scale.domain).toEqual([1_160_000, 1_260_000]);
    expect(scale.ticks).toEqual([1_160_000, 1_180_000, 1_200_000, 1_220_000, 1_240_000, 1_260_000]);
  });

  it("keeps zero when the data sits close to it", () => {
    expect(fitScale([40, 180])!.domain[0]).toBe(0);
  });

  it("keeps zero when the data crosses it", () => {
    const [lo, hi] = fitScale([-5, 3])!.domain;
    expect(lo).toBeLessThan(-5);
    expect(hi).toBeGreaterThan(3);
  });

  it("frames an all-negative level below zero", () => {
    expect(fitScale([-400, -380])!.domain).toEqual([-410, -370]);
  });

  it("gives a flat or all-zero series a real range", () => {
    const flat = fitScale([100, 100])!;
    expect(flat.domain[1]).toBeGreaterThan(flat.domain[0]);
    const zero = fitScale([0, 0])!;
    expect(zero.domain[1]).toBeGreaterThan(zero.domain[0]);
  });

  it("ignores gaps and returns null with nothing to frame", () => {
    expect(fitScale([null, undefined, 5, 6])).not.toBeNull();
    expect(fitScale([null, "x"])).toBeNull();
  });

  it("produces ticks free of float dust", () => {
    expect(fitScale([1.23, 1.31])!.ticks).toEqual([1.2, 1.225, 1.25, 1.275, 1.3, 1.325]);
  });
});

describe("scaleTickFormat", () => {
  it("prints neighbouring ticks distinctly on a large, narrow range", () => {
    const scale = fitScale([1_180_000, 1_240_000])!;
    const labels = scale.ticks.map(scaleTickFormat(scale));
    expect(labels).toEqual(["$1.16M", "$1.18M", "$1.2M", "$1.22M", "$1.24M", "$1.26M"]);
    expect(new Set(labels).size).toBe(labels.length);
  });

  it("keeps cents when the step needs them", () => {
    const scale = fitScale([1.23, 1.31])!;
    expect(scale.ticks.map(scaleTickFormat(scale))).toContain("$1.225");
  });
});

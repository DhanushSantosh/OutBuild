"use client";

import { useEffect, useRef } from "react";

interface Point3 {
  x: number;
  y: number;
  z: number;
}

/**
 * Bespoke real-time 3D perspective architectural sculpture for OutBuild's hero:
 * Precision concentric calibration rings, a central interlocking geometric datum,
 * and independent trajectories orbiting cleanly across separated planes.
 * Pure high-DPI Canvas — 60fps, redraws cleanly on resize, crisp static frame on reduced motion.
 */
export function SpatialFieldCanvas() {
  const canvasRef = useRef<HTMLCanvasElement>(null);

  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) return;
    const ctx = canvas.getContext("2d");
    if (!ctx) return;

    const reduced =
      typeof window !== "undefined" &&
      window.matchMedia("(prefers-reduced-motion: reduce)").matches;

    let width = 0;
    let height = 0;
    let dpr = 1;
    let time = 1.85;
    let lastTs = performance.now();
    let rafId = 0;

    const pointer = { tx: 0, ty: 0, x: 0, y: 0 };

    const project = (
      p: Point3,
      rotX: number,
      rotY: number,
      cx: number,
      cy: number,
      scale: number,
    ) => {
      const cosY = Math.cos(rotY);
      const sinY = Math.sin(rotY);
      const x1 = p.x * cosY - p.z * sinY;
      const z1 = p.x * sinY + p.z * cosY;

      const cosX = Math.cos(rotX);
      const sinX = Math.sin(rotX);
      const y2 = p.y * cosX - z1 * sinX;
      const z2 = p.y * sinX + z1 * cosX;

      const focal = 4.4;
      const depth = focal / Math.max(1.2, focal - z2);
      return {
        x: cx + x1 * scale * depth,
        y: cy + y2 * scale * depth,
        z: z2,
        depth,
      };
    };

    const auroraStops: [number, number, number][] = [
      [56, 189, 248], // #38BDF8 Sky Cyan
      [99, 102, 241], // #6366F1 Electric Indigo
      [52, 211, 153], // #34D399 Telemetry Emerald
      [34, 211, 238], // #22D3EE Precision Cyan
    ];

    const sampleAurora = (pos: number): [number, number, number] => {
      const n = auroraStops.length;
      const w = ((pos % n) + n) % n;
      const i = Math.floor(w);
      const frac = w - i;
      const a = auroraStops[i]!;
      const b = auroraStops[(i + 1) % n]!;
      return [
        Math.round(a[0] + (b[0] - a[0]) * frac),
        Math.round(a[1] + (b[1] - a[1]) * frac),
        Math.round(a[2] + (b[2] - a[2]) * frac),
      ];
    };

    const orbits = [
      { radius: 1.04, tiltX: 0.48, tiltZ: -0.24, speed: 0.34, phase: 0.6, isSignal: true, accent: "#38BDF8" },
      { radius: 1.32, tiltX: -0.38, tiltZ: 0.3, speed: -0.25, phase: 2.35, isSignal: false, accent: "#F4F4F5" },
      { radius: 1.58, tiltX: 0.18, tiltZ: 0.48, speed: 0.19, phase: 4.25, isSignal: false, accent: "#A1A1AA" },
    ];

    const orbitPoint = (
      radius: number,
      angle: number,
      tiltX: number,
      tiltZ: number,
    ): Point3 => {
      const x0 = Math.cos(angle) * radius;
      const z0 = Math.sin(angle) * radius;
      const y1 = -z0 * Math.sin(tiltX);
      const z1 = z0 * Math.cos(tiltX);
      const x2 = x0 * Math.cos(tiltZ) - y1 * Math.sin(tiltZ);
      const y2 = x0 * Math.sin(tiltZ) + y1 * Math.cos(tiltZ);
      return { x: x2, y: y2, z: z1 };
    };

    const cubeEdges: [Point3, Point3][] = [
      [{ x: -0.48, y: -0.48, z: -0.48 }, { x: 0.48, y: -0.48, z: -0.48 }],
      [{ x: -0.48, y: -0.48, z: -0.48 }, { x: -0.48, y: 0.48, z: -0.48 }],
      [{ x: -0.48, y: -0.48, z: -0.48 }, { x: -0.48, y: -0.48, z: 0.48 }],
      [{ x: 0.48, y: -0.48, z: -0.48 }, { x: 0.48, y: -0.48, z: 0.48 }],
      [{ x: -0.48, y: 0.48, z: -0.48 }, { x: -0.48, y: 0.48, z: 0.48 }],
      [{ x: 0.48, y: 0.48, z: 0.48 }, { x: -0.48, y: 0.48, z: 0.48 }],
      [{ x: 0.48, y: 0.48, z: 0.48 }, { x: 0.48, y: -0.48, z: 0.48 }],
      [{ x: 0.48, y: 0.48, z: 0.48 }, { x: 0.48, y: 0.48, z: -0.48 }],
      [{ x: -0.48, y: 0.48, z: 0.48 }, { x: -0.48, y: -0.48, z: 0.48 }],
      [{ x: 0.48, y: -0.48, z: 0.48 }, { x: -0.48, y: -0.48, z: 0.48 }],
      [{ x: 0.48, y: 0.48, z: -0.48 }, { x: 0.48, y: -0.48, z: -0.48 }],
      [{ x: 0.48, y: 0.48, z: -0.48 }, { x: -0.48, y: 0.48, z: -0.48 }],
    ];

    const renderFrame = () => {
      if (width <= 0 || height <= 0) return;

      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
      ctx.clearRect(0, 0, width, height);

      const isWide = width >= 860;
      const cx = isWide ? width * 0.74 : width * 0.78;
      const cy = isWide ? height * 0.47 : height * 0.24;
      const scale = Math.min(width, height) * (isWide ? 0.29 : 0.24);

      const rotX = 0.46 + pointer.y;
      const rotY = time * 0.14 + pointer.x;

      // Subtle machined optical sheen behind the sculpture (achromatic, zero loud glow)
      const grad = ctx.createRadialGradient(cx, cy, 4, cx, cy, scale * 1.9);
      grad.addColorStop(0, "rgba(255, 255, 255, 0.045)");
      grad.addColorStop(0.55, "rgba(255, 255, 255, 0.014)");
      grad.addColorStop(1, "rgba(9, 9, 11, 0)");
      ctx.fillStyle = grad;
      ctx.beginPath();
      ctx.arc(cx, cy, scale * 1.9, 0, Math.PI * 2);
      ctx.fill();

      // Precision outer calibration dial + axial hairlines
      ctx.save();
      const outerR = scale * 1.72;
      ctx.strokeStyle = "rgba(244, 244, 245, 0.13)";
      ctx.lineWidth = 1;
      ctx.beginPath();
      ctx.arc(cx, cy, outerR, 0, Math.PI * 2);
      ctx.stroke();

      // Subtle crosshair axes
      ctx.strokeStyle = "rgba(244, 244, 245, 0.055)";
      ctx.beginPath();
      ctx.moveTo(cx - outerR - 18, cy);
      ctx.lineTo(cx + outerR + 18, cy);
      ctx.moveTo(cx, cy - outerR - 18);
      ctx.lineTo(cx, cy + outerR + 18);
      ctx.stroke();

      for (let i = 0; i < 60; i++) {
        const a = (i / 60) * Math.PI * 2;
        const major = i % 5 === 0;
        const inner = major ? outerR - 9 : outerR - 4;
        ctx.strokeStyle = major ? "rgba(244, 244, 245, 0.24)" : "rgba(244, 244, 245, 0.1)";
        ctx.beginPath();
        ctx.moveTo(cx + Math.cos(a) * inner, cy + Math.sin(a) * inner);
        ctx.lineTo(cx + Math.cos(a) * outerR, cy + Math.sin(a) * outerR);
        ctx.stroke();
      }
      ctx.restore();

      // Equatorial reference plane
      ctx.beginPath();
      const eqSteps = 96;
      for (let i = 0; i <= eqSteps; i++) {
        const a = (i / eqSteps) * Math.PI * 2;
        const p = project({ x: Math.cos(a) * 1.46, y: 0, z: Math.sin(a) * 1.46 }, rotX, rotY, cx, cy, scale);
        if (i === 0) ctx.moveTo(p.x, p.y);
        else ctx.lineTo(p.x, p.y);
      }
      ctx.strokeStyle = "rgba(244, 244, 245, 0.09)";
      ctx.lineWidth = 1;
      ctx.stroke();

      // Slow Signal Aurora phase synced to the 14s brand cycle (static Signal Cyan under reduced motion)
      const auroraPhase = reduced ? 0 : ((time - 1.85) / 14) * auroraStops.length;
      const [ar, ag, ab] = sampleAurora(auroraPhase);
      const [br, bg, bb] = sampleAurora(auroraPhase + 1.15);

      // Calibrated orbital paths + luminous trails + trajectory nodes
      for (const orb of orbits) {
        ctx.beginPath();
        const segs = 110;
        for (let i = 0; i <= segs; i++) {
          const a = (i / segs) * Math.PI * 2;
          const pt = orbitPoint(orb.radius, a, orb.tiltX, orb.tiltZ);
          const pr = project(pt, rotX, rotY, cx, cy, scale);
          if (i === 0) ctx.moveTo(pr.x, pr.y);
          else ctx.lineTo(pr.x, pr.y);
        }
        ctx.strokeStyle = "rgba(244, 244, 245, 0.17)";
        ctx.lineWidth = 1;
        ctx.stroke();

        const headAngle = orb.phase + time * orb.speed;
        const trailLen = 0.82;
        const trailSegs = 30;
        for (let i = 0; i < trailSegs; i++) {
          const t0 = i / trailSegs;
          const t1 = (i + 1) / trailSegs;
          const dir = orb.speed >= 0 ? -1 : 1;
          const a0 = headAngle + dir * t0 * trailLen;
          const a1 = headAngle + dir * t1 * trailLen;
          const p0 = project(orbitPoint(orb.radius, a0, orb.tiltX, orb.tiltZ), rotX, rotY, cx, cy, scale);
          const p1 = project(orbitPoint(orb.radius, a1, orb.tiltX, orb.tiltZ), rotX, rotY, cx, cy, scale);
          ctx.beginPath();
          ctx.moveTo(p0.x, p0.y);
          ctx.lineTo(p1.x, p1.y);
          const alpha = (1 - t0) * 0.85;
          if (orb.isSignal) {
            const sr = Math.round(ar + (br - ar) * t0);
            const sg = Math.round(ag + (bg - ag) * t0);
            const sb = Math.round(ab + (bb - ab) * t0);
            ctx.strokeStyle = `rgba(${sr}, ${sg}, ${sb}, ${alpha.toFixed(3)})`;
          } else {
            ctx.strokeStyle = `rgba(244, 244, 245, ${(alpha * 0.78).toFixed(3)})`;
          }
          ctx.lineWidth = 1.8;
          ctx.stroke();
        }

        const headPt = project(
          orbitPoint(orb.radius, headAngle, orb.tiltX, orb.tiltZ),
          rotX,
          rotY,
          cx,
          cy,
          scale,
        );
        ctx.beginPath();
        ctx.arc(headPt.x, headPt.y, 3.6 * headPt.depth, 0, Math.PI * 2);
        ctx.fillStyle = orb.isSignal ? `rgb(${ar}, ${ag}, ${ab})` : orb.accent;
        ctx.fill();
      }

      // Interlocking central geometric datum wireframe
      for (const [a, b] of cubeEdges) {
        const pa = project(a, rotX, rotY, cx, cy, scale);
        const pb = project(b, rotX, rotY, cx, cy, scale);
        const avgZ = (pa.z + pb.z) * 0.5;
        const alpha = Math.max(0.18, Math.min(0.68, 0.38 + avgZ * 0.34));
        ctx.beginPath();
        ctx.moveTo(pa.x, pa.y);
        ctx.lineTo(pb.x, pb.y);
        ctx.strokeStyle = `rgba(244, 244, 245, ${alpha.toFixed(3)})`;
        ctx.lineWidth = 1.15;
        ctx.stroke();
      }

      // Signal Aurora precision center datum
      const center = project({ x: 0, y: 0, z: 0 }, rotX, rotY, cx, cy, scale);
      const coreGrad = ctx.createLinearGradient(center.x - 5, center.y - 5, center.x + 5, center.y + 5);
      coreGrad.addColorStop(0, `rgb(${ar}, ${ag}, ${ab})`);
      coreGrad.addColorStop(1, `rgb(${br}, ${bg}, ${bb})`);
      ctx.fillStyle = coreGrad;
      ctx.fillRect(center.x - 4.5, center.y - 4.5, 9, 9);
    };

    const resize = () => {
      const rect = canvas.getBoundingClientRect();
      width = Math.max(320, rect.width);
      height = Math.max(320, rect.height);
      dpr = Math.min(2, window.devicePixelRatio || 1);
      canvas.width = Math.round(width * dpr);
      canvas.height = Math.round(height * dpr);
      renderFrame();
    };
    resize();

    const ro = new ResizeObserver(resize);
    ro.observe(canvas);

    const onPointerMove = (e: PointerEvent) => {
      if (reduced) return;
      const rect = canvas.getBoundingClientRect();
      pointer.tx = ((e.clientX - rect.left) / Math.max(1, rect.width) - 0.5) * 0.42;
      pointer.ty = ((e.clientY - rect.top) / Math.max(1, rect.height) - 0.5) * 0.32;
    };
    window.addEventListener("pointermove", onPointerMove, { passive: true });

    const tick = (now: number) => {
      const dt = Math.min(0.05, Math.max(0.001, (now - lastTs) / 1000));
      lastTs = now;
      time += dt;
      pointer.x += (pointer.tx - pointer.x) * (1 - Math.exp(-dt * 4.5));
      pointer.y += (pointer.ty - pointer.y) * (1 - Math.exp(-dt * 4.5));
      renderFrame();
      rafId = window.requestAnimationFrame(tick);
    };

    if (!reduced) {
      rafId = window.requestAnimationFrame(tick);
    }

    return () => {
      window.cancelAnimationFrame(rafId);
      ro.disconnect();
      window.removeEventListener("pointermove", onPointerMove);
    };
  }, []);

  return <canvas ref={canvasRef} className="spatial-field-canvas" aria-hidden="true" />;
}

import { useId } from "react";

export function BrandMark({
  className = "brand-mark",
  animated = true,
}: {
  className?: string;
  animated?: boolean;
}) {
  const rawId = useId();
  const safeId = rawId.replace(/[^a-zA-Z0-9_-]/g, "");
  const staticGradId = `ob-aurora-static-${safeId}`;
  const liveGradId = `ob-aurora-live-${safeId}`;

  return (
    <svg className={className} viewBox="0 0 32 32" fill="none" aria-hidden="true">
      <defs>
        <linearGradient id={staticGradId} x1="18" y1="6" x2="26" y2="14" gradientUnits="userSpaceOnUse">
          <stop offset="0%" stopColor="#38BDF8" />
          <stop offset="52%" stopColor="#6366F1" />
          <stop offset="100%" stopColor="#34D399" />
        </linearGradient>
        {animated ? (
          <linearGradient id={liveGradId} x1="18" y1="6" x2="26" y2="14" gradientUnits="userSpaceOnUse">
            <stop offset="0%" stopColor="#38BDF8">
              <animate
                attributeName="stop-color"
                values="#38BDF8;#6366F1;#34D399;#22D3EE;#38BDF8"
                dur="14s"
                repeatCount="indefinite"
              />
            </stop>
            <stop offset="52%" stopColor="#6366F1">
              <animate
                attributeName="stop-color"
                values="#6366F1;#34D399;#22D3EE;#38BDF8;#6366F1"
                dur="14s"
                repeatCount="indefinite"
              />
            </stop>
            <stop offset="100%" stopColor="#34D399">
              <animate
                attributeName="stop-color"
                values="#34D399;#22D3EE;#38BDF8;#6366F1;#34D399"
                dur="14s"
                repeatCount="indefinite"
              />
            </stop>
          </linearGradient>
        ) : null}
      </defs>
      <rect
        x="0.5"
        y="0.5"
        width="31"
        height="31"
        rx="7"
        fill="var(--ob-bg-surface)"
        stroke="var(--ob-border-default)"
        strokeWidth="1"
      />
      <path
        d="M15.5 9H10.5A4.5 4.5 0 0 0 6 13.5V21.5A4.5 4.5 0 0 0 10.5 26H18.5A4.5 4.5 0 0 0 23 21.5V16.5H19V20.8A1.2 1.2 0 0 1 17.8 22H11.2A1.2 1.2 0 0 1 10 20.8V14.2A1.2 1.2 0 0 1 11.2 13H15.5V9Z"
        fill="currentColor"
      />
      {animated ? (
        <>
          <path
            className="brand-mark__quadrant--live"
            d="M18.5 6H21.5A4.5 4.5 0 0 1 26 10.5V13.5H22V11.2A1.2 1.2 0 0 0 20.8 10H18.5V6Z"
            fill={`url(#${liveGradId})`}
          />
          <path
            className="brand-mark__quadrant--static"
            d="M18.5 6H21.5A4.5 4.5 0 0 1 26 10.5V13.5H22V11.2A1.2 1.2 0 0 0 20.8 10H18.5V6Z"
            fill={`url(#${staticGradId})`}
          />
        </>
      ) : (
        <path
          d="M18.5 6H21.5A4.5 4.5 0 0 1 26 10.5V13.5H22V11.2A1.2 1.2 0 0 0 20.8 10H18.5V6Z"
          fill={`url(#${staticGradId})`}
        />
      )}
    </svg>
  );
}

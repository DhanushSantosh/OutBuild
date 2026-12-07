"use client";

import { useEffect } from "react";

const hydrationAttributeName = "data-outbuild-hydrated";
const hydrationEventName = "outbuild:hydrated";

export function MotionHydrationBridge() {
  useEffect(() => {
    document.documentElement.setAttribute(hydrationAttributeName, "true");
    window.dispatchEvent(new Event(hydrationEventName));
  }, []);

  return null;
}

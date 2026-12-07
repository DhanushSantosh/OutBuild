export function BrandMark() {
  return (
    <svg className="brand-mark" viewBox="0 0 32 32" fill="none" aria-hidden="true">
      <rect width="32" height="32" rx="7" className="brand-mark__bg" />
      <path d="M7 9.5A2.5 2.5 0 0 1 9.5 7H19.5v4H11v8.5H7V9.5Z" className="brand-mark__ink" />
      <path d="M25 22.5a2.5 2.5 0 0 1-2.5 2.5H12.5v-4H21v-8.5h4v10Z" className="brand-mark__ink" />
      <rect x="13.5" y="13.5" width="5" height="5" rx="1" className="brand-mark__ink" />
    </svg>
  );
}

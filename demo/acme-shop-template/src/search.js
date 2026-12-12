// Product search for the (fictional) Acme Shop.
export const products = [
  { id: 1, name: 'Red Mug', tags: ['kitchen', 'mug'] },
  { id: 2, name: 'Blue Mug', tags: ['kitchen', 'mug'] },
  { id: 3, name: 'Desk Lamp', tags: ['office', 'light'] },
];

export function search(query) {
  const q = String(query).trim().toLowerCase();
  if (q === '') return [];
  return products.filter((p) => p.name.toLowerCase().includes(q) || p.tags.includes(q));
}

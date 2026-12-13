// Тарифы и дневные лимиты Force Click Cloud.
// guest — без входа, free — с аккаунтом, pro — подписка, owner — владелец (email в секрете OWNER_EMAILS).

export const PLANS = ["guest", "free", "pro", "owner"];

/** Лимит, начиная с которого показываем «без лимита». */
export const UNLIMITED = 9999;

const LIMITS = {
  guest: { ai: 35, currency: 5 },
  free: { ai: 50, currency: 15 },
  pro: { ai: 500, currency: UNLIMITED },
  owner: { ai: UNLIMITED, currency: UNLIMITED },
};

export const FEATURES = ["ai", "currency"];

export function limitsFor(plan) {
  return { ...(LIMITS[plan] || LIMITS.guest) };
}

/** Пересказ страниц через Cloud — только Pro и владелец. */
export function canSummarize(plan) {
  return plan === "pro" || plan === "owner";
}

/** Цены Pro в рублях (Робокасса принимает рубли; иностранная карта спишет эквивалент в своей валюте). */
export const OFFERS = {
  month: { amount: "149.00", months: 1, label: "149 ₽" },
  year: { amount: "1190.00", months: 12, label: "1 190 ₽" },
};

export const PRICES = { monthly: OFFERS.month.label, yearly: OFFERS.year.label };

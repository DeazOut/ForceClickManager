// Тарифы и дневные лимиты Force Click Cloud. Все функции бесплатны; Pro больше нет.
// guest — без входа, free — с аккаунтом, owner — владелец (email в секрете OWNER_EMAILS).

export const PLANS = ["guest", "free", "owner"];

/** Лимит, начиная с которого показываем «без лимита». */
export const UNLIMITED = 9999;

/** «Без лимита» для вошедших — при разумном использовании: защитный предел ответов в сутки (бесплатный объём Workers AI общий на всех). */
export const FAIR_USE = 500;

const LIMITS = {
  guest: { ai: 100, currency: UNLIMITED },
  free: { ai: FAIR_USE, currency: UNLIMITED },
  owner: { ai: UNLIMITED, currency: UNLIMITED },
};

export const FEATURES = ["ai", "currency"];

export function limitsFor(plan) {
  return { ...(LIMITS[plan] || LIMITS.guest) };
}

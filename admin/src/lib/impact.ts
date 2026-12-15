import type { DaaraStatus, NeedCategory, NeedStatus } from "./api";

export const DAARA_STATUS_LABELS: Record<DaaraStatus, string> = {
  pending: "En attente du comité",
  approved: "Validé (visible)",
  rejected: "Refusé",
  suspended: "Suspendu (masqué)",
};

export const NEED_STATUS_LABELS: Record<NeedStatus, string> = {
  pending: "À valider",
  open: "Ouvert",
  funded: "Objectif atteint",
  closed: "Clôturé",
  rejected: "Refusé",
  withdrawn: "Retiré",
};

export const NEED_CATEGORY_LABELS: Record<NeedCategory, string> = {
  food: "Nourriture",
  books: "Corans et fournitures",
  lighting: "Éclairage",
  water: "Eau",
  health: "Santé",
  shelter: "Abri et réparations",
  teacher_support: "Soutien aux enseignants",
  other: "Autre",
};

const XOF = new Intl.NumberFormat("fr-FR", { maximumFractionDigits: 0 });

export function formatXof(n: number): string {
  return `${XOF.format(n)} FCFA`;
}

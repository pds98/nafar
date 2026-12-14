import type { CourseLevel, CourseStatus, CourseStepIn, StepState, SurahOut, TeacherStatus } from "./api";

export const TEACHER_STATUS_LABELS: Record<TeacherStatus, string> = {
  pending: "En attente du comité",
  approved: "Validé",
  rejected: "Refusé",
  suspended: "Suspendu",
};

export const COURSE_STATUS_LABELS: Record<CourseStatus, string> = {
  draft: "Brouillon",
  published: "Publié",
  archived: "Archivé",
};

export const LEVEL_LABELS: Record<CourseLevel, string> = {
  beginner: "Débutant",
  intermediate: "Intermédiaire",
  advanced: "Avancé",
};

export const LANGUAGE_LABELS: Record<string, string> = { fr: "Français", en: "English", ar: "العربية", wo: "Wolof" };

export const STEP_STATE_LABELS: Record<StepState, string> = {
  learning: "En cours",
  ready: "Prêt à réciter",
  validated: "Validé",
};

export function riwayaLabel(r: string): string {
  return r === "warsh" ? "Warsh" : "Hafs";
}

/** "1. Al-Faatiha (الفَاتِحة) 1–7", or the bare reference when metadata is not loaded yet. */
export function stepLabel(step: CourseStepIn, surahs: SurahOut[] | null): string {
  const s = surahs?.[step.surah - 1];
  const name = s ? `${s.name_translit} (${s.name_ar})` : `Sourate ${step.surah}`;
  const whole = s && step.ayah_from === 1 && step.ayah_to === s.ayahs;
  return `${step.surah}. ${name}${whole ? "" : ` ${step.ayah_from}–${step.ayah_to}`}`;
}

/** Talents: shared labels and the waveform drawn for jurors ("la voix d'abord"). */

export const COMPETITION_STATUS_LABELS: Record<string, string> = {
  draft: "Brouillon",
  open: "Candidatures ouvertes",
  judging: "Évaluation en cours",
  published: "Résultats publiés",
};

export const SUBMISSION_STATUS_LABELS: Record<string, string> = {
  uploading: "Envoi en cours",
  processing: "Préparation",
  ready: "Prête",
  duplicate: "Doublon (à vérifier)",
  rejected: "Refusée",
  withdrawn: "Retirée",
};

/** Static waveform from the server's 64 peaks (0..100). Decorative: the audio player is the content. */
export function Waveform({ peaks }: { peaks: number[] }) {
  const w = 320;
  const h = 56;
  const bar = peaks.length > 0 ? w / peaks.length : w;
  return (
    <svg
      viewBox={`0 0 ${w} ${h}`}
      width="100%"
      height={h}
      aria-hidden="true"
      className="waveform"
    >
      {peaks.map((p, i) => {
        const bh = Math.max(2, (p / 100) * h);
        return (
          <rect
            key={i}
            x={i * bar + bar * 0.15}
            y={(h - bh) / 2}
            width={bar * 0.7}
            height={bh}
            rx={bar * 0.3}
            fill="currentColor"
          />
        );
      })}
    </svg>
  );
}

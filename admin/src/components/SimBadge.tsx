/** Visible marker for features that are simulated in this MVP (SMS, streaming, payments...). */
export function SimBadge({ label = "Simulé", title }: { label?: string; title?: string }) {
  return (
    <span className="badge simulated" title={title ?? "Fonctionnalité simulée — aucun service réel n'est connecté"}>
      {label}
    </span>
  );
}

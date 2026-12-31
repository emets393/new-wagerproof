import { useNavigate } from 'react-router-dom';
import { useFreemiumAccess } from '@/hooks/useFreemiumAccess';
import { OutliersDashboard } from '@/features/outliers/components/OutliersDashboard';
import { PAYWALL_ROUTE } from '@/lib/routes';

/**
 * Outliers: the iOS Outliers tab (see src/features/outliers/). The route keeps
 * the old "Today in Sports" name so existing links still work.
 */
export default function TodayInSports() {
  const { isFreemiumUser } = useFreemiumAccess();
  const navigate = useNavigate();
  if (!isFreemiumUser) return <OutliersDashboard />;
  return (
    <OutliersDashboard
      locked={(
        <div className="wps-empty wps-lockcard">
          <strong>Unlock Outliers</strong>
          <p>See every team, coach, ref and player trend on today&apos;s slate.</p>
          <button type="button" className="wps-btn is-green" onClick={() => navigate(PAYWALL_ROUTE)}>See plans</button>
        </div>
      )}
    />
  );
}

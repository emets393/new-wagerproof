import { ChartLine, Search, Trophy } from 'lucide-react';
import { Link, useLocation } from 'react-router-dom';
import { useAuth } from '@/contexts/AuthContext';
import './surface.css';

/** SF Symbols' brain.head.profile, which lucide has no match for. */
function BrainHead() {
  return (
    <svg width="22" height="22" viewBox="0 0 24 24" fill="currentColor" aria-hidden>
      <path fillRule="evenodd" d="M12.6 2C7.3 2 4 5.500 4 10.200c0 2.600.9 4.300 2.300 5.900V21a1 1 0 0 0 1 1h7.200a1 1 0 0 0 1-1v-2h1.700a2 2 0 0 0 2-2v-2.800l1.300-.5c.6-.2.800-.8.500-1.300L19.600 9.600C19.500 5.100 16.600 2 12.600 2Zm-1.900 3.300c.6-.6 1.600-.6 2.200 0 .9-.2 1.800.3 2 1.200.9.200 1.500 1.100 1.200 2 .500.800.200 1.800-.7 2.200-.2.900-1.200 1.400-2 1-.200.700-.7 1.200-1.300 1.500v2.300h-1.400v-2.400c-.900.200-1.800-.4-2-1.300-.9 0-1.700-.8-1.600-1.800-.8-.5-1-1.600-.4-2.300 0-1 .9-1.700 1.800-1.500.3-.7 1.300-1.200 2.200-.9Z" />
    </svg>
  );
}

const TABS = [
  { to: '/picks', label: 'Home', icon: <Trophy size={22} fill="currentColor" strokeWidth={1.6} aria-hidden /> },
  { to: '/agents', label: 'Agents', icon: <BrainHead /> },
  { to: '/today-in-sports', label: 'Outliers', icon: <ChartLine size={22} aria-hidden /> },
];

// Games and Props belong to Home on iOS, so they keep the bar with Home lit.
const HOME = ['/picks', '/games', '/props'];
const SHOWN = new Set([...TABS.map((tab) => tab.to), ...HOME, '/search']);
/** A research page, profile or player is open full screen. */
const HIDE_WITH = ['pick', 'selected', 'game', 'player', 'open'];

/** The native floating tab bar. Phones only, and hidden once a pick or profile is open. */
export function PhoneTabBar() {
  const { user } = useAuth();
  const { pathname, search } = useLocation();
  const params = new URLSearchParams(search);
  if (!user || !SHOWN.has(pathname) || HIDE_WITH.some((key) => params.has(key))) return null;
  return (
    <div className="wps-tabbar">
      <nav aria-label="Main">
        {TABS.map((tab) => (
          <Link key={tab.to} to={tab.to} aria-current={pathname === tab.to || (tab.to === '/picks' && HOME.includes(pathname)) ? 'page' : undefined}>{tab.icon}{tab.label}</Link>
        ))}
      </nav>
      <Link to="/search" aria-label="Search" aria-current={pathname === '/search' ? 'page' : undefined}><Search size={23} /></Link>
    </div>
  );
}

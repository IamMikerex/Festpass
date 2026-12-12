import { useState } from 'react';
import { Database as DbIcon, MapPin, KeyRound, FileText, ShieldCheck, Play, Pencil, Trash2, Plus, Ban } from 'lucide-react';
import { api } from '../../lib/api';
import { useFetch } from '../../lib/useFetch';
import { useAuth } from '../../lib/auth';
import { Alert, Badge, Empty, ErrorState, Field, Loading, Modal, Tabs, useToast } from '../../components/ui';
import { TicketsBarChart } from '../../components/charts';

/* Every write on this page goes straight to MySQL. When MySQL refuses (1062 unique, 1451 parent still
   referenced, 1452 unknown foreign key, 1644 trigger rule) the API returns the code and a plain message. */
const CODE_HELP = {
  1062: 'Duplicate value: a UNIQUE constraint rejected it',
  1451: 'Delete refused: other rows still reference this one (ON DELETE RESTRICT)',
  1452: 'Foreign key check failed: the referenced row does not exist',
  1644: 'Business rule: a trigger raised SIGNAL',
  3819: 'CHECK constraint violated',
};

function DbError({ error }) {
  if (!error) return null;
  const code = error.details && error.details.mysql_code;
  return (
    <Alert kind="error">
      {code && <b style={{ marginRight: 8 }}>MySQL error {code}</b>}{error.message}
      {code && CODE_HELP[code] && <div className="tiny muted">{CODE_HELP[code]}</div>}
    </Alert>
  );
}

function DataTable({ rows, max = 200 }) {
  if (!rows || rows.length === 0) return <Empty icon={DbIcon} title="No rows">The query returned an empty result.</Empty>;
  const cols = Object.keys(rows[0]);
  return (
    <div className="table-wrap"><table className="table">
      <thead><tr>{cols.map((c) => <th key={c}>{c}</th>)}</tr></thead>
      <tbody>{rows.slice(0, max).map((r, i) => (
        <tr key={i}>{cols.map((c) => <td key={c} className="small">{r[c] === null ? <span className="muted">NULL</span> : String(r[c])}</td>)}</tr>
      ))}</tbody>
    </table></div>
  );
}

function useAction() {
  const [error, setError] = useState(null);
  const toast = useToast();
  const run = async (fn, ok) => {
    setError(null);
    try { await fn(); if (ok) toast.success(ok); return true; } catch (x) { setError(x); return false; }
  };
  return { error, setError, run };
}

/* ------------------------------------------------------------------ Venues */
function VenuesTab({ canWrite }) {
  const { data, loading, error, reload } = useFetch(() => api.get('/data/venues'), []);
  const [form, setForm] = useState({ venue_name: '', city: '' });
  const [editing, setEditing] = useState(null);
  const act = useAction();
  if (loading) return <Loading />;
  if (error) return <ErrorState error={error} onRetry={reload} />;
  return (
    <div className="stack">
      <p className="muted small">Table <code>Venues</code> (3NF: festivals point to a venue with <code>venue_id</code> instead of repeating name and city). Try adding a duplicate (1062) or deleting a venue that still has festivals (1451).</p>
      <DbError error={act.error} />
      {canWrite && (
        <form className="row" onSubmit={async (e) => { e.preventDefault(); if (await act.run(() => api.post('/data/venues', form), 'Venue created')) { setForm({ venue_name: '', city: '' }); reload(true); } }}>
          <input className="input" style={{ flex: '2 1 200px' }} placeholder="Venue name" required value={form.venue_name} onChange={(e) => setForm({ ...form, venue_name: e.target.value })} />
          <input className="input" style={{ flex: '1 1 140px' }} placeholder="City" required value={form.city} onChange={(e) => setForm({ ...form, city: e.target.value })} />
          <button className="btn btn-primary"><Plus size={16} />Add venue</button>
        </form>
      )}
      <div className="table-wrap"><table className="table">
        <thead><tr><th>venue_id</th><th>Venue</th><th>City</th><th>Festivals here</th><th /></tr></thead>
        <tbody>{data.venues.map((v) => (
          <tr key={v.venue_id}>
            <td className="small">{v.venue_id}</td><td><b>{v.venue_name}</b></td><td>{v.city}</td>
            <td className="small">{v.festival_count ? `${v.festival_count}: ${v.festivals}` : <span className="muted">none</span>}</td>
            <td className="right nowrap">{canWrite && <>
              <button className="btn btn-ghost btn-sm" onClick={() => setEditing({ ...v })}><Pencil size={14} />Edit</button>
              <button className="btn btn-ghost btn-sm" style={{ color: 'var(--danger)' }}
                onClick={async () => { if (await act.run(() => api.del(`/data/venues/${v.venue_id}`), 'Venue deleted')) reload(true); }}><Trash2 size={14} />Delete</button>
            </>}</td>
          </tr>
        ))}</tbody>
      </table></div>
      {editing && (
        <Modal title={`Edit venue #${editing.venue_id}`} onClose={() => setEditing(null)}>
          <form className="stack" onSubmit={async (e) => { e.preventDefault(); if (await act.run(() => api.put(`/data/venues/${editing.venue_id}`, { venue_name: editing.venue_name, city: editing.city }), 'Venue updated')) { setEditing(null); reload(true); } }}>
            <DbError error={act.error} />
            <Field label="Venue name"><input className="input" required value={editing.venue_name} onChange={(e) => setEditing({ ...editing, venue_name: e.target.value })} /></Field>
            <Field label="City"><input className="input" required value={editing.city} onChange={(e) => setEditing({ ...editing, city: e.target.value })} /></Field>
            <div className="row" style={{ justifyContent: 'flex-end' }}><button type="button" className="btn btn-outline" onClick={() => setEditing(null)}>Cancel</button><button className="btn btn-primary">Save</button></div>
          </form>
        </Modal>
      )}
    </div>
  );
}

/* ------------------------------------------------------------------- Roles */
function RolesTab({ canWrite }) {
  const { data, loading, error, reload } = useFetch(() => Promise.all([api.get('/data/roles'), api.get('/admin/users')]), []);
  const [form, setForm] = useState({ role_name: '', role_description: '' });
  const [assign, setAssign] = useState({ user_id: '', role_id: '' });
  const [editing, setEditing] = useState(null);
  const act = useAction();
  if (loading) return <Loading />;
  if (error) return <ErrorState error={error} onRetry={reload} />;
  const [{ roles }, { users }] = data;
  return (
    <div className="stack">
      <p className="muted small">Table <code>Roles</code> replaces the old <code>Users.role</code> ENUM. Each user has exactly one role, so <code>Users.role_id</code> is a foreign key (many users to one role) and no junction table is needed.</p>
      <DbError error={act.error} />
      <div className="table-wrap"><table className="table">
        <thead><tr><th>role_id</th><th>role_name</th><th>role_description</th><th>Users</th><th /></tr></thead>
        <tbody>{roles.map((r) => (
          <tr key={r.role_id}>
            <td className="small">{r.role_id}</td><td><Badge value={r.role_name}>{r.role_name}</Badge></td>
            <td className="small">{r.role_description}</td><td>{r.user_count}</td>
            <td className="right nowrap">{canWrite && <>
              <button className="btn btn-ghost btn-sm" onClick={() => setEditing({ ...r })}><Pencil size={14} />Edit</button>
              <button className="btn btn-ghost btn-sm" style={{ color: 'var(--danger)' }}
                onClick={async () => { if (await act.run(() => api.del(`/data/roles/${r.role_id}`), 'Role deleted')) reload(true); }}><Trash2 size={14} />Delete</button>
            </>}</td>
          </tr>
        ))}</tbody>
      </table></div>
      {canWrite && (
        <div className="grid-2">
          <form className="card stack" onSubmit={async (e) => { e.preventDefault(); if (await act.run(() => api.post('/data/roles', form), 'Role created')) { setForm({ role_name: '', role_description: '' }); reload(true); } }}>
            <h3>Create a role</h3>
            <Field label="role_name" hint="Upper case, e.g. VOLUNTEER"><input className="input" required value={form.role_name} onChange={(e) => setForm({ ...form, role_name: e.target.value })} /></Field>
            <Field label="role_description"><input className="input" required value={form.role_description} onChange={(e) => setForm({ ...form, role_description: e.target.value })} /></Field>
            <button className="btn btn-primary"><Plus size={16} />Insert into Roles</button>
          </form>
          <form className="card stack" onSubmit={async (e) => { e.preventDefault(); if (await act.run(() => api.patch(`/data/users/${assign.user_id}/role`, { role_id: Number(assign.role_id) }), 'Role assigned')) reload(true); }}>
            <h3>Assign a role (UPDATE Users SET role_id)</h3>
            <Field label="User"><select className="select" required value={assign.user_id} onChange={(e) => setAssign({ ...assign, user_id: e.target.value })}>
              <option value="">Choose a user</option>{users.map((u) => <option key={u.user_id} value={u.user_id}>{u.full_name} · {u.role}</option>)}
            </select></Field>
            <Field label="role_id" hint="Typed on purpose: try 99 to see MySQL error 1452"><input className="input" type="number" min={1} required value={assign.role_id} onChange={(e) => setAssign({ ...assign, role_id: e.target.value })} /></Field>
            <button className="btn btn-primary">Update</button>
          </form>
        </div>
      )}
      {editing && (
        <Modal title={`Edit role #${editing.role_id}`} onClose={() => setEditing(null)}>
          <form className="stack" onSubmit={async (e) => { e.preventDefault(); if (await act.run(() => api.put(`/data/roles/${editing.role_id}`, { role_name: editing.role_name, role_description: editing.role_description }), 'Role updated')) { setEditing(null); reload(true); } }}>
            <DbError error={act.error} />
            <Field label="role_name"><input className="input" required value={editing.role_name} onChange={(e) => setEditing({ ...editing, role_name: e.target.value })} /></Field>
            <Field label="role_description"><input className="input" required value={editing.role_description} onChange={(e) => setEditing({ ...editing, role_description: e.target.value })} /></Field>
            <div className="row" style={{ justifyContent: 'flex-end' }}><button type="button" className="btn btn-outline" onClick={() => setEditing(null)}>Cancel</button><button className="btn btn-primary">Save</button></div>
          </form>
        </Modal>
      )}
    </div>
  );
}

/* -------------------------------------------------------- Legal documents */
function DocumentsTab({ canWrite }) {
  const { data, loading, error, reload } = useFetch(() => api.get('/data/invoices?limit=60'), []);
  const [cancel, setCancel] = useState(null);
  const act = useAction();
  if (loading) return <Loading />;
  if (error) return <ErrorState error={error} onRetry={reload} />;
  return (
    <div className="stack">
      <p className="muted small">Gapless numbering: <code>sp_issue_document</code> locks the counter row in <code>DocumentSequences</code> with <code>SELECT … FOR UPDATE</code> inside the payment transaction. A rollback undoes the increment, so no number is lost; a wrong document is cancelled, never deleted or renumbered.</p>
      <DbError error={act.error} />
      <h3>Gap audit (view v_invoice_gap_audit)</h3>
      <DataTable rows={data.audit} />
      <h3>Latest documents (view v_invoice_register)</h3>
      <div className="table-wrap"><table className="table">
        <thead><tr><th>Number</th><th>Type</th><th>Amount</th><th>VAT</th><th>Issued</th><th>Status</th><th /></tr></thead>
        <tbody>{data.invoices.map((d) => (
          <tr key={d.invoice_id}>
            <td><b>{d.document_no}</b></td><td className="small">{d.document_type}</td>
            <td>{d.amount.toFixed(2)} {d.currency}</td><td className="small">{d.vat_amount.toFixed(2)}</td>
            <td className="small">{d.issued_at}</td>
            <td><Badge value={d.status === 'ISSUED' ? 'ACTIVE' : 'CANCELLED'}>{d.status}</Badge>{d.cancel_reason && <div className="tiny muted">{d.cancel_reason}</div>}</td>
            <td className="right nowrap">{canWrite && d.status === 'ISSUED' && <>
              <button className="btn btn-ghost btn-sm" onClick={() => setCancel({ ...d, reason: '' })}><Ban size={14} />Cancel (archive)</button>
              <button className="btn btn-ghost btn-sm" style={{ color: 'var(--danger)' }} title="MySQL refuses this on purpose"
                onClick={() => act.run(() => api.del(`/data/invoices/${d.invoice_id}`))}><Trash2 size={14} />Try delete</button>
            </>}</td>
          </tr>
        ))}</tbody>
      </table></div>
      {cancel && (
        <Modal title={`Cancel ${cancel.document_no}`} onClose={() => setCancel(null)}>
          <form className="stack" onSubmit={async (e) => { e.preventDefault(); if (await act.run(() => api.post(`/data/invoices/${cancel.invoice_id}/cancel`, { reason: cancel.reason }), 'Document cancelled; its number stays used')) { setCancel(null); reload(true); } }}>
            <Alert kind="warning">The number {cancel.document_no} is never reused. The correction gets the next number.</Alert>
            <Field label="Reason"><input className="input" required minLength={3} value={cancel.reason} onChange={(e) => setCancel({ ...cancel, reason: e.target.value })} /></Field>
            <div className="row" style={{ justifyContent: 'flex-end' }}><button type="button" className="btn btn-outline" onClick={() => setCancel(null)}>Back</button><button className="btn btn-primary">Cancel document</button></div>
          </form>
        </Modal>
      )}
    </div>
  );
}

/* ---------------------------------------------------------------- KVKK */
function KvkkTab() {
  const [view, setView] = useState('users');
  const { data, loading, error, reload } = useFetch(() => api.get(`/data/kvkk/${view}`), [view]);
  return (
    <div className="stack">
      <p className="muted small">KVKK / GDPR data minimisation: reports read masked views. Card numbers are never stored (only <code>card_last4</code>); TCKN is not collected at all because date of birth is enough for the age rule.</p>
      <div className="row">{['users', 'payments', 'vendors'].map((v) => (
        <button key={v} className={`btn btn-sm ${view === v ? 'btn-primary' : 'btn-outline'}`} onClick={() => setView(v)}>v_{v}_masked</button>
      ))}</div>
      {loading ? <Loading /> : error ? <ErrorState error={error} onRetry={reload} /> : <DataTable rows={data.rows} />}
    </div>
  );
}

/* ----------------------------------------------------------- SQL queries */
function QueriesTab() {
  const list = useFetch(() => api.get('/data/queries'), []);
  const [key, setKey] = useState('Q1');
  const result = useFetch(() => api.get(`/data/queries/${key}`), [key]);
  if (list.loading) return <Loading />;
  if (list.error) return <ErrorState error={list.error} onRetry={list.reload} />;
  const q = list.data.queries.find((x) => x.key === key);
  return (
    <div className="stack">
      <p className="muted small">These are the exact statements of <code>sql/03_business_queries.sql</code>, executed now on the live MySQL database inside a read-only transaction.</p>
      <div className="row">{list.data.queries.map((x) => (
        <button key={x.key} className={`btn btn-sm ${key === x.key ? 'btn-primary' : 'btn-outline'}`} onClick={() => setKey(x.key)}><Play size={14} />{x.key}</button>
      ))}</div>
      {q && <><h3>{q.key}: {q.title}</h3><pre className="card small" style={{ whiteSpace: 'pre-wrap', overflowX: 'auto', maxHeight: 280 }}>{q.sql}</pre></>}
      {result.loading ? <Loading /> : result.error ? <DbError error={result.error} /> : <>
        <p className="small muted">{result.data.row_count} rows</p>
        {key === 'Q1' && result.data.rows.length > 0 && (
          <div style={{ height: 260 }}><TicketsBarChart data={result.data.rows} x="name" y="total_revenue" name="Net revenue (TRY)" yWidth={70} /></div>
        )}
        <DataTable rows={result.data.rows} />
      </>}
    </div>
  );
}

export default function Database() {
  const { user } = useAuth();
  const canWrite = user.role === 'ORGANIZER';
  const [tab, setTab] = useState('queries');
  const tabs = [
    { id: 'queries', label: 'SQL analytics', icon: Play },
    { id: 'venues', label: 'Venues', icon: MapPin },
    { id: 'roles', label: 'Roles', icon: KeyRound },
    { id: 'documents', label: 'Legal documents', icon: FileText },
    { id: 'kvkk', label: 'KVKK views', icon: ShieldCheck },
  ];
  return (
    <>
      <div className="page-head">
        <div><h1>Database console</h1><p>Live CRUD, constraint errors, masked views and analytics, straight from MySQL.</p></div>
      </div>
      <Tabs tabs={tabs} value={tab} onChange={setTab} />
      <div className="card mt-2">
        {tab === 'queries' && <QueriesTab />}
        {tab === 'venues' && <VenuesTab canWrite={canWrite} />}
        {tab === 'roles' && <RolesTab canWrite={canWrite} />}
        {tab === 'documents' && <DocumentsTab canWrite={canWrite} />}
        {tab === 'kvkk' && <KvkkTab />}
      </div>
    </>
  );
}

@extends('pay.layout')
@section('title', 'Paiement FeexPay')
@section('content')
  <div class="brand"><img class="logo" src="/brand/mark-512.png" alt="" style="padding:0;background:none"><div><strong>{{ config('erp.name') }}</strong><div class="muted">Paiement sécurisé FeexPay @if($sandbox)· mode test @endif</div></div></div>
  @if ($error)<div class="err">{{ $error }}</div>@endif
  <form class="card" method="post" action="{{ url('/payments/'.$tx->id.'/feexpay') }}" id="f">
    @csrf
    <h1>{{ $meta['description'] ?? 'Paiement' }}</h1>
    <div class="amount">{{ number_format($tx->amount, 0, ',', ' ') }} {{ in_array($tx->currency, ['XOF', 'XAF']) ? 'F CFA' : $tx->currency }}</div>

    <label class="lbl" for="country">Pays</label>
    <select name="country" id="country" class="in">
      @foreach ($networks as $code => $c)
        <option value="{{ $code }}" @selected(old('country', $country) === $code)>{{ $c['country'] }} (+{{ $c['code'] }})</option>
      @endforeach
    </select>

    <label class="lbl">Moyen de paiement</label>
    <div id="nets" class="nets"></div>

    <div id="momo">
      <label class="lbl" for="phone">Numéro à débiter</label>
      <input class="in" id="phone" name="phone" type="tel" inputmode="tel" autocomplete="tel" required placeholder="07 07 00 00 00" value="{{ old('phone', $meta['phone'] ?? '') }}">
      <p class="muted" id="hint" style="margin:6px 0 0"></p>
    </div>
    <div id="card" style="display:none">
      <label class="lbl" for="name">Nom et prénom du titulaire</label>
      <input class="in" id="name" name="name" autocomplete="name" value="{{ old('name', $meta['name'] ?? '') }}">
      <label class="lbl" for="email">E-mail (reçu)</label>
      <input class="in" id="email" name="email" type="email" autocomplete="email" value="{{ old('email', $meta['email'] ?? '') }}">
      <label class="lbl" for="city">Ville</label>
      <input class="in" id="city" name="city" autocomplete="address-level2" value="{{ old('city') }}">
    </div>
    <input type="hidden" name="network" id="network" value="{{ old('network') }}">
    <button class="btn" style="text-align:center" id="go">Payer</button>
    <a class="btn alt" style="text-align:center;text-decoration:none" href="{{ url('/payments/'.$tx->id.'/return?cancel=1') }}">Annuler</a>
  </form>
  <style>
    .lbl { display:block; font-size:13px; font-weight:700; margin:14px 0 6px; }
    .in { width:100%; padding:12px 14px; border:1px solid var(--line); border-radius:12px; font-size:16px; background:#fff; }
    .nets { display:grid; grid-template-columns:repeat(auto-fill,minmax(140px,1fr)); gap:8px; }
    .net { padding:12px; border:1.5px solid var(--line); border-radius:12px; background:#fff; font-size:14px; font-weight:600; cursor:pointer; text-align:center; }
    .net[aria-pressed="true"] { border-color: var(--blue); background:#EEF4FF; color: var(--blue); }
  </style>
  <script>
    const NETS = @json($networks);
    const CARDS = @json($cards);
    const REDIRECT = ['orange_ci', 'wave_ci', 'moov_ci', 'djamo_ci', 'orange_sn', 'wave_sn', 'wave_bf'];
    const country = document.getElementById('country'), box = document.getElementById('nets'), net = document.getElementById('network');
    const phone = document.getElementById('phone'), hint = document.getElementById('hint'), go = document.getElementById('go');
    function pick(k) {
      net.value = k;
      box.querySelectorAll('.net').forEach(b => b.setAttribute('aria-pressed', b.dataset.k === k ? 'true' : 'false'));
      const card = k === 'card';
      document.getElementById('momo').style.display = card ? 'none' : '';
      document.getElementById('card').style.display = card ? '' : 'none';
      phone.required = !card;
      ['name', 'email', 'city'].forEach(id => document.getElementById(id).required = card);
      hint.textContent = card ? '' : (REDIRECT.includes(k)
        ? 'Vous serez dirigé vers la page de ' + NETS[country.value].networks[k] + ' pour valider.'
        : 'Une demande de paiement arrivera sur ce téléphone : validez-la avec votre code secret.');
      go.textContent = card ? 'Payer par carte' : 'Payer avec ' + NETS[country.value].networks[k];
    }
    function draw() {
      const c = NETS[country.value];
      box.innerHTML = '';
      const items = Object.entries(c.networks);
      if (CARDS) items.push(['card', 'Carte bancaire']);
      for (const [k, label] of items) {
        const b = document.createElement('button');
        b.type = 'button'; b.className = 'net'; b.dataset.k = k; b.textContent = label;
        b.onclick = () => pick(k);
        box.appendChild(b);
      }
      phone.placeholder = '+' + c.code + ' …';
      pick(items.some(([k]) => k === net.value) ? net.value : items[0][0]);
    }
    country.addEventListener('change', () => { net.value = ''; draw(); });
    document.getElementById('f').addEventListener('submit', () => { go.disabled = true; go.textContent = 'Envoi de la demande…'; });
    draw();
  </script>
@endsection

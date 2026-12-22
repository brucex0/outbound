import { Hono } from "hono";
import { z } from "zod";
import type { AppEnv } from "../types/hono.js";
import { requireDatabase } from "../services/database.js";
import { CURRENT_TERMS_EFFECTIVE_DATE, CURRENT_TERMS_VERSION } from "../services/legal.js";
import { getPrismaClient } from "../services/prisma.js";

const router = new Hono<AppEnv>();
const IOS_APP_STORE_URL = "https://apps.apple.com/us/app/plainstride/id6800191455";
const ANDROID_CLOSED_TESTING_URL = process.env.ANDROID_BETA_URL?.trim()
  || "https://play.google.com/store/apps/details?id=com.plainstride.outbound";
const androidWaitlistSchema = z.object({
  email: z.string().trim().email().max(254),
  companyWebsite: z.string().trim().max(200).optional().default(""),
});

type AndroidWaitlistResult = "accepted" | "invalid" | "spam_rejected" | "failed";

function logAndroidWaitlistSubmission(result: AndroidWaitlistResult) {
  console.info(JSON.stringify({
    event: "android_waitlist_submitted",
    schemaVersion: 1,
    source: "marketing_home",
    result,
  }));
}

const pageShell = ({
  title,
  description,
  path,
  content,
}: {
  title: string;
  description: string;
  path: string;
  content: string;
}) => `<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>${title}</title>
  <meta name="description" content="${description}">
  <meta name="theme-color" content="#f5f2e9">
  <meta property="og:type" content="website">
  <meta property="og:site_name" content="Plainstride">
  <meta property="og:title" content="${title}">
  <meta property="og:description" content="${description}">
  <meta property="og:url" content="https://plainstride.ai${path}">
  <style>
    :root {
      color-scheme: light;
      --ink: #172019;
      --muted: #667069;
      --paper: #f5f2e9;
      --card: #fffdf8;
      --moss: #315c40;
      --lime: #ddec8a;
      --coral: #eb744c;
      --line: rgba(23, 32, 25, .12);
      font-family: ui-rounded, "SF Pro Rounded", -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif;
      font-synthesis: none;
    }
    * { box-sizing: border-box; }
    html { scroll-behavior: smooth; }
    body { margin: 0; background: var(--paper); color: var(--ink); }
    a { color: inherit; }
    .site-nav { width: min(1120px, calc(100% - 40px)); margin: 0 auto; min-height: 78px; display: flex; align-items: center; justify-content: space-between; gap: 24px; }
    .brand { display: inline-flex; align-items: center; gap: 10px; font-size: 1.06rem; font-weight: 760; letter-spacing: -.02em; text-decoration: none; }
    .brand-mark { width: 34px; height: 34px; display: grid; place-items: center; border-radius: 11px; background: var(--ink); color: var(--lime); font-size: 1rem; transform: rotate(-4deg); }
    .nav-links { display: flex; align-items: center; gap: 24px; color: var(--muted); font-size: .92rem; }
    .nav-links a { text-decoration: none; }
    .nav-links a:hover { color: var(--ink); }
    .nav-pill { padding: 10px 16px; border: 1px solid var(--line); border-radius: 999px; background: rgba(255,255,255,.5); color: var(--ink) !important; }
    main { overflow: hidden; }
    .wrap { width: min(1120px, calc(100% - 40px)); margin: 0 auto; }
    .eyebrow { margin: 0 0 15px; color: var(--moss); font-size: .76rem; font-weight: 760; letter-spacing: .12em; text-transform: uppercase; }
    h1, h2, h3, p { margin-top: 0; }
    h1, h2, h3 { letter-spacing: -.045em; }
    h1 { max-width: 770px; margin-bottom: 24px; font-size: clamp(3.35rem, 8vw, 6.8rem); font-weight: 650; line-height: .92; }
    h2 { margin-bottom: 18px; font-size: clamp(2rem, 4.6vw, 3.8rem); font-weight: 620; line-height: 1; }
    h3 { margin-bottom: 10px; font-size: 1.22rem; }
    p { color: var(--muted); line-height: 1.65; }
    .hero { position: relative; padding: 94px 0 112px; }
    .hero::after { content: ""; position: absolute; z-index: -1; width: 480px; height: 480px; right: -120px; top: 0; border-radius: 50%; background: radial-gradient(circle at 35% 35%, var(--lime), rgba(221,236,138,.15) 65%, transparent 66%); }
    .hero-copy { max-width: 700px; }
    .lede { max-width: 610px; margin-bottom: 34px; font-size: clamp(1.08rem, 2vw, 1.3rem); }
    .actions { display: flex; flex-wrap: wrap; gap: 12px; }
    .button { display: inline-flex; min-height: 50px; align-items: center; justify-content: center; padding: 0 21px; border-radius: 999px; background: var(--ink); color: white; font-weight: 700; text-decoration: none; }
    .button.secondary { background: transparent; border: 1px solid var(--line); color: var(--ink); }
    .hero-note { display: inline-flex; align-items: center; gap: 8px; margin-top: 22px; color: var(--muted); font-size: .88rem; }
    .pulse { width: 8px; height: 8px; border-radius: 50%; background: var(--coral); box-shadow: 0 0 0 5px rgba(235,116,76,.13); }
    .moment { display: grid; grid-template-columns: 1.05fr .95fr; gap: 60px; align-items: center; padding: 80px 0 115px; }
    .phone { position: relative; width: min(360px, 88vw); margin: 0 auto; padding: 13px; border-radius: 48px; background: #101512; box-shadow: 0 35px 90px rgba(23,32,25,.2); transform: rotate(-2deg); }
    .phone-screen { min-height: 610px; padding: 28px 20px 22px; border-radius: 37px; background: linear-gradient(165deg, #f9f7ef, #e9eddd); overflow: hidden; }
    .phone-top { display: flex; justify-content: space-between; color: #6b746e; font-size: .76rem; }
    .today-label { margin: 66px 0 7px; color: var(--moss); font-size: .72rem; font-weight: 800; letter-spacing: .12em; text-transform: uppercase; }
    .phone h3 { font-size: 2.05rem; line-height: 1; }
    .workout-card { margin-top: 28px; padding: 20px; border-radius: 24px; background: var(--card); box-shadow: 0 12px 35px rgba(23,32,25,.08); }
    .workout-card small { color: var(--muted); }
    .workout-title { margin: 8px 0 22px; font-size: 1.32rem; font-weight: 720; }
    .workout-row { display: flex; gap: 8px; }
    .metric { flex: 1; padding: 11px; border-radius: 14px; background: #eef1e5; }
    .metric strong, .metric span { display: block; }
    .metric strong { font-size: .96rem; }
    .metric span { margin-top: 3px; color: var(--muted); font-size: .68rem; }
    .start { margin-top: 18px; padding: 14px; border-radius: 16px; background: var(--coral); color: white; font-weight: 750; text-align: center; }
    .quote { max-width: 520px; }
    .quote-mark { font-size: 4.8rem; color: var(--coral); line-height: .6; }
    .quote blockquote { margin: 18px 0 24px; font-size: clamp(1.7rem, 3.4vw, 2.7rem); font-weight: 590; letter-spacing: -.035em; line-height: 1.12; }
    .feature-section { padding: 110px 0; background: var(--ink); color: #f8f5ec; }
    .feature-section p { color: #aeb8b0; }
    .feature-section .eyebrow { color: var(--lime); }
    .feature-grid { display: grid; grid-template-columns: repeat(3, 1fr); gap: 16px; margin-top: 46px; }
    .feature { min-height: 245px; padding: 26px; border: 1px solid rgba(255,255,255,.12); border-radius: 26px; background: rgba(255,255,255,.035); }
    .feature-num { display: block; margin-bottom: 64px; color: var(--lime); font-size: .78rem; }
    .feature p { margin-bottom: 0; font-size: .94rem; }
    .download { padding: 110px 0; text-align: center; }
    .download-card { position: relative; max-width: 840px; margin: 0 auto; padding: clamp(42px, 8vw, 78px); border-radius: 42px; background: var(--lime); overflow: hidden; }
    .download-card::before { content: ""; position: absolute; width: 220px; height: 220px; left: -70px; bottom: -100px; border: 34px solid rgba(23,32,25,.09); border-radius: 50%; }
    .download-intro { max-width: 540px; margin: 0 auto 34px; color: #405044; }
    .download-card .button { position: relative; }
    .platform-grid { position: relative; display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 14px; text-align: left; }
    .platform-card { display: flex; min-height: 255px; flex-direction: column; align-items: flex-start; padding: 27px; border: 1px solid rgba(23,32,25,.12); border-radius: 26px; background: rgba(255,253,248,.74); }
    .platform-card p { margin-bottom: 22px; color: #405044; }
    .platform-card .button { margin-top: auto; }
    .platform-label { display: inline-flex; margin-bottom: 22px; padding: 6px 10px; border-radius: 999px; background: rgba(23,32,25,.08); color: var(--moss); font-size: .7rem; font-weight: 800; letter-spacing: .09em; text-transform: uppercase; }
    .waitlist-form { width: 100%; margin-top: auto; }
    .waitlist-fields { display: flex; align-items: stretch; flex-direction: column; gap: 8px; }
    .waitlist-fields input { min-width: 0; flex: 1; min-height: 50px; padding: 0 16px; border: 1px solid rgba(23,32,25,.2); border-radius: 999px; background: var(--card); color: var(--ink); font: inherit; outline: none; }
    .waitlist-fields input:focus { border-color: var(--moss); box-shadow: 0 0 0 3px rgba(49,92,64,.14); }
    .waitlist-fields .button { width: 100%; flex: 0 0 auto; border: 0; cursor: pointer; font: inherit; }
    .waitlist-fields .button:disabled { cursor: wait; opacity: .68; }
    .form-note { margin: 10px 3px 0 !important; color: #536158 !important; font-size: .76rem; line-height: 1.45 !important; }
    .form-note a { text-underline-offset: 2px; }
    .honeypot { position: absolute !important; width: 1px !important; height: 1px !important; padding: 0 !important; margin: -1px !important; overflow: hidden !important; clip: rect(0, 0, 0, 0) !important; white-space: nowrap !important; border: 0 !important; }
    .toast { position: fixed; z-index: 10; right: 22px; bottom: 22px; max-width: min(380px, calc(100% - 44px)); padding: 15px 18px; border-radius: 16px; background: var(--ink); color: white; font-size: .9rem; font-weight: 650; box-shadow: 0 16px 44px rgba(23,32,25,.24); }
    .toast.error { background: #8b382c; }
    .toast[hidden] { display: none; }
    .legal { max-width: 760px; padding: 76px 0 120px; }
    .legal h1 { font-size: clamp(2.8rem, 7vw, 5rem); }
    .legal h2 { margin-top: 46px; font-size: 1.45rem; letter-spacing: -.025em; }
    .legal h3 { margin-top: 28px; font-size: 1.02rem; letter-spacing: -.015em; }
    .legal li { margin-bottom: 9px; color: var(--muted); line-height: 1.55; }
    .legal-card { margin: 28px 0; padding: 22px 24px; border: 1px solid var(--line); border-radius: 20px; background: var(--card); }
    footer { border-top: 1px solid var(--line); }
    .footer-inner { width: min(1120px, calc(100% - 40px)); min-height: 118px; margin: 0 auto; display: flex; align-items: center; justify-content: space-between; gap: 28px; color: var(--muted); font-size: .86rem; }
    .footer-links { display: flex; flex-wrap: wrap; gap: 22px; }
    .footer-links a { text-decoration: none; }
    @media (max-width: 760px) {
      .site-nav { min-height: 66px; }
      .nav-links a:not(.nav-pill) { display: none; }
      .hero { padding: 66px 0 80px; }
      .moment { grid-template-columns: 1fr; padding: 45px 0 85px; }
      .quote { order: -1; }
      .feature-grid { grid-template-columns: 1fr; }
      .feature { min-height: 200px; }
      .feature-num { margin-bottom: 40px; }
      .platform-grid { grid-template-columns: 1fr; }
      .platform-card { min-height: auto; }
      .footer-inner { padding: 28px 0; align-items: flex-start; flex-direction: column; }
    }
  </style>
</head>
<body>
  <header>
    <nav class="site-nav" aria-label="Main navigation">
      <a class="brand" href="/"><span class="brand-mark" aria-hidden="true">P</span>Plainstride</a>
      <div class="nav-links">
        <a href="/#how-it-works">How it works</a>
        <a href="/support">Support</a>
        <a class="nav-pill" href="${IOS_APP_STORE_URL}" target="_blank" rel="noopener noreferrer">App Store</a>
      </div>
    </nav>
  </header>
  <main>${content}</main>
  <footer>
    <div class="footer-inner">
      <span>© 2026 Plainstride Labs Inc.</span>
      <div class="footer-links"><a href="/support">Support</a><a href="/terms">Terms</a><a href="/privacy">Privacy</a><a href="/health">System status</a></div>
    </div>
  </footer>
</body>
</html>`;

router.get("/", (c) => c.html(pageShell({
  title: "Plainstride — Your adaptive running companion",
  description: "A running companion that adapts today's workout to your goals, readiness, recent training, and real life.",
  path: "/",
  content: `
    <section class="hero wrap">
      <div class="hero-copy">
        <p class="eyebrow">Run the day you're in</p>
        <h1>A guide that keeps pace with real life.</h1>
        <p class="lede">Plainstride turns your goals, readiness, recent training, and available time into one clear answer: what should I do today?</p>
        <div class="actions"><a class="button" href="#how-it-works">See how it works</a><a class="button secondary" href="${IOS_APP_STORE_URL}" target="_blank" rel="noopener noreferrer">Download for iPhone</a><a class="button secondary" href="${ANDROID_CLOSED_TESTING_URL}" target="_blank" rel="noopener noreferrer">Join Android closed testing</a></div>
        <div class="hero-note"><span class="pulse" aria-hidden="true"></span>Available for iPhone · Android closed testing open</div>
      </div>
    </section>
    <section class="moment wrap" id="how-it-works">
      <div class="phone" aria-label="A preview of today's workout in Plainstride">
        <div class="phone-screen">
          <div class="phone-top"><span>9:41</span><span>Plainstride</span></div>
          <p class="today-label">Today</p>
          <h3>Easy miles.<br>Clear head.</h3>
          <div class="workout-card">
            <small>Your adjusted workout</small>
            <div class="workout-title">Easy aerobic run</div>
            <div class="workout-row">
              <div class="metric"><strong>35 min</strong><span>Duration</span></div>
              <div class="metric"><strong>Easy</strong><span>Effort</span></div>
            </div>
            <div class="start">Start run</div>
          </div>
        </div>
      </div>
      <div class="quote">
        <span class="quote-mark" aria-hidden="true">“</span>
        <blockquote>Training should fit your life—not ask your life to fit a spreadsheet.</blockquote>
        <p>Plainstride notices when the week changes, explains the adjustment, and keeps the next step simple enough to start.</p>
      </div>
    </section>
    <section class="feature-section">
      <div class="wrap">
        <p class="eyebrow">One connected rhythm</p>
        <h2>Before, during, and after every run.</h2>
        <div class="feature-grid">
          <article class="feature"><span class="feature-num">01 · TODAY</span><h3>Know what to do</h3><p>Adaptive guidance grounded in your goal, readiness, training history, weather, and actual schedule.</p></article>
          <article class="feature"><span class="feature-num">02 · THE RUN</span><h3>Stay present</h3><p>GPS recording, optional spoken guidance, Live Activities, photos, and private live sharing when you choose.</p></article>
          <article class="feature"><span class="feature-num">03 · PROGRESS</span><h3>See momentum</h3><p>Weekly trends, records, race predictions, gear mileage, and reflections that value consistency over perfection.</p></article>
        </div>
      </div>
    </section>
    <section class="download wrap" id="download">
      <div class="download-card">
        <p class="eyebrow">Choose your platform</p>
        <h2>Your next run starts here.</h2>
        <p class="download-intro">Get one clear, adaptive answer for what to do today—on iPhone and in Android closed testing.</p>
        <div class="platform-grid">
          <section class="platform-card" aria-labelledby="iphone-title">
            <span class="platform-label">Available now</span>
            <h3 id="iphone-title">Plainstride for iPhone</h3>
            <p>Download the full running companion today from the App Store.</p>
            <a class="button" href="${IOS_APP_STORE_URL}" target="_blank" rel="noopener noreferrer">Download on the App Store</a>
          </section>
          <section class="platform-card" aria-labelledby="android-title">
            <span class="platform-label">Android closed testing</span>
            <h3 id="android-title">Plainstride for Android</h3>
            <p>Join the Google Play closed test to install Plainstride on your Android device.</p>
            <a class="button" href="${ANDROID_CLOSED_TESTING_URL}" target="_blank" rel="noopener noreferrer">Join closed testing</a>
          </section>
        </div>
      </div>
    </section>
    `,
})));

router.post("/waitlist/android", async (c) => {
  const unavailable = requireDatabase(c);
  if (unavailable) return unavailable;

  const body = await c.req.json().catch(() => null);
  const parsed = androidWaitlistSchema.safeParse(body);
  if (!parsed.success) {
    logAndroidWaitlistSubmission("invalid");
    return c.json({ error: "Enter a valid email address." }, 400);
  }

  if (parsed.data.companyWebsite) {
    logAndroidWaitlistSubmission("spam_rejected");
    return c.json({ ok: true }, 201);
  }

  const email = parsed.data.email.toLowerCase();
  try {
    await getPrismaClient().androidWaitlistEntry.upsert({
      where: { email },
      create: { email, source: "marketing_home" },
      update: { source: "marketing_home" },
    });
    logAndroidWaitlistSubmission("accepted");
    return c.json({ ok: true }, 201);
  } catch {
    logAndroidWaitlistSubmission("failed");
    console.error("[android-waitlist] Could not persist waitlist submission.");
    return c.json({ error: "Could not join the waitlist right now." }, 503);
  }
});

router.get("/support", (c) => c.html(pageShell({
  title: "Plainstride Support",
  description: "Help, feedback, and installation guidance for Plainstride.",
  path: "/support",
  content: `
    <article class="legal wrap">
      <p class="eyebrow">Support</p>
      <h1>We're here for the run.</h1>
      <p class="lede">Plainstride is available for iPhone and through Google Play closed testing for Android. Your feedback helps us make every part of the experience clearer and more dependable.</p>
      <div class="legal-card"><h3>Report a bug or suggestion on iPhone</h3><p>When no activity is recording, shake your iPhone twice to open <strong>Send feedback</strong>. Describe what happened, optionally annotate the captured screenshot, then submit the report. You can also open <strong>Me → Settings → Send feedback</strong>.</p></div>
      <div class="legal-card"><h3>Website and Android support</h3><p>Email <a href="mailto:info@plainstride.com">info@plainstride.com</a> for website help, Android installation or closed-testing assistance, or account and privacy requests.</p></div>
      <h2>Common questions</h2>
      <h3>How do I install Plainstride?</h3><p><a href="${IOS_APP_STORE_URL}" target="_blank" rel="noopener noreferrer">Download Plainstride from the App Store</a> for iPhone, or <a href="${ANDROID_CLOSED_TESTING_URL}" target="_blank" rel="noopener noreferrer">join the Google Play closed test</a> to install it on Android.</p>
      <h3>Why is a permission requested?</h3><p>Location supports user-started outdoor recording and local running conditions. Apple Health on iPhone and Health Connect on Android can optionally import fitness data and save completed workouts. Camera and photo access, microphone and speech features, music integrations, notifications, and live sharing are requested only when you use their related features. You can manage permissions in iOS or Android settings.</p>
      <h3>How do I delete my account?</h3><p>Open <strong>Me → Settings → Delete Account</strong>. Plainstride may ask you to confirm your Apple or Google identity, then deletes your server account data, clears local Plainstride data, and signs you out.</p>
      <h3>Is Plainstride medical advice?</h3><p>No. Plainstride provides general fitness guidance and is not a medical service. Stop exercising and seek appropriate professional care if you feel unwell or unsafe.</p>
      <h2>iPhone beta feedback</h2><p>TestFlight users can also submit a screenshot and comment directly from the TestFlight app. Crash reports and tester feedback appear privately to the Plainstride team in App Store Connect.</p>
    </article>`,
})));

router.get("/terms", (c) => c.html(pageShell({
  title: "Plainstride Terms of Service",
  description: "The terms that govern use of the Plainstride app and related services.",
  path: "/terms",
  content: `
    <article class="legal wrap">
      <p class="eyebrow">Terms of service</p>
      <h1>Move well. Treat people well.</h1>
      <p class="lede">These Terms govern your use of the Plainstride iPhone and Android apps and related services operated by Plainstride Labs Inc. Effective ${CURRENT_TERMS_EFFECTIVE_DATE}. Version ${CURRENT_TERMS_VERSION}.</p>
      <div class="legal-card"><strong>Plainstride provides general fitness information and tools. It does not provide medical care, diagnosis, or emergency services.</strong></div>

      <h2>1. Agreement and eligibility</h2>
      <p>By creating an account, signing in, or using Plainstride, you agree to these Terms and acknowledge our <a href="/privacy">Privacy Policy</a>. You must be at least 13 years old to use Plainstride. If you are under the age of legal majority where you live, a parent or legal guardian must authorize your use.</p>

      <h2>2. The service</h2>
      <p>Plainstride offers activity recording, training plans, personalized and AI-assisted fitness guidance, progress tools, social features, live-location sharing, and integrations with Apple, Google, and other services. The apps are available for iPhone and Android; Android access is currently through Google Play closed testing. Features may vary by platform and release channel and may be added, changed, suspended, or removed as the service evolves.</p>

      <h2>3. Fitness, health, and outdoor safety</h2>
      <p>Training suggestions, readiness adjustments, race predictions, generated guidance, and spoken cues are informational and may be incomplete, delayed, or inaccurate. They are not a substitute for your judgment or advice from a qualified health professional. You are responsible for deciding whether an activity is appropriate for you.</p>
      <p>Calculated health and fitness data—including calorie, pace, distance, speed, training-load, recovery, and similar estimates—may be approximate because they depend on available workout, sensor, and profile information. Do not treat these calculations as medical information, a diagnosis, or a basis for medical decisions.</p>
      <p>Stop exercising and seek appropriate care if you feel pain, faintness, illness, or danger. Do not interact with Plainstride when doing so would distract you from traffic, terrain, weather, other people, or your surroundings. Plainstride cannot guarantee route safety, GPS accuracy, live-share delivery, or that another person will monitor a shared link.</p>

      <h2>4. Accounts and security</h2>
      <p>Provide accurate information, keep control of your sign-in account and device, and notify us through <a href="/support">Support</a> if you believe your account is being misused. You are responsible for activity under your account unless caused by our failure to use reasonable security measures.</p>

      <h2>5. Social features and acceptable use</h2>
      <p>You may not use Plainstride to harass, threaten, impersonate, exploit, deceive, discriminate against, or endanger another person; publish illegal, hateful, sexually exploitative, or rights-infringing material; distribute spam or malware; scrape or probe the service; evade safety controls; or interfere with another person's use.</p>
      <p>Use live-location and invitation links only with people you trust. Do not share another person's private information, location, activity, photo, or message without permission. We may remove content, limit visibility, suspend features, or terminate accounts when reasonably necessary to protect people, the service, or legal rights.</p>

      <h2>6. Your content</h2>
      <p>You retain ownership of content you submit. You give Plainstride a limited, worldwide, non-exclusive license to host, process, reproduce, and display that content only as needed to operate, secure, improve, and provide the features you choose. This license ends when the content is deleted from our systems, subject to reasonable backup, security, and legal retention.</p>
      <p>You represent that you have the rights and permissions needed to submit and share your content. Feedback and suggestions may be used without restriction or compensation, but we will handle personal information in accordance with the Privacy Policy.</p>

      <h2>7. Plainstride property</h2>
      <p>Plainstride, its software, design, branding, and service content are owned by Plainstride Labs Inc. or its licensors. These Terms give you a personal, limited, revocable, non-transferable right to use the service. They do not permit you to copy, sell, reverse engineer, or create derivative services except where applicable law expressly allows it.</p>

      <h2>8. Third-party services</h2>
      <p>Features may depend on Apple services, Google Play, Google Sign-In, Health Connect, mapping, weather, music, health, AI, speech, notification, or other third-party services. Your use of those services may be governed by separate terms. Plainstride is not responsible for third-party availability, content, or actions, but remains responsible for its own obligations under applicable law and the Privacy Policy.</p>

      <h2>9. Availability and beta changes</h2>
      <p>Plainstride is provided on an “as available” basis. To the extent permitted by law, we do not promise uninterrupted availability or that every prediction, route, plan, sync, notification, or generated response will be accurate or error-free. Beta data or features may be reset when necessary to maintain or improve the service.</p>

      <h2>10. Suspension, termination, and deletion</h2>
      <p>You may stop using Plainstride, sign out, or delete your account in <strong>Me → Settings → Delete Account</strong>. We may suspend or terminate access for a material or repeated breach of these Terms, safety risks, unlawful conduct, or threats to the service. Provisions that by their nature should survive termination—including ownership, disclaimers, and responsibility for prior conduct—will survive.</p>

      <h2>11. Disclaimers and responsibility</h2>
      <p>To the fullest extent permitted by applicable law, Plainstride Labs Inc. and its providers disclaim implied warranties of merchantability, fitness for a particular purpose, and non-infringement. To the fullest extent permitted by law, they will not be liable for indirect, incidental, special, consequential, or punitive damages, lost data, lost profits, or personal decisions made in reliance on the service. Nothing in these Terms excludes rights or liability that cannot legally be excluded.</p>

      <h2>12. Changes to these Terms</h2>
      <p>We may update these Terms as the service changes. We will update the effective date and version above. If a change materially affects your rights or responsibilities, Plainstride will provide additional notice and ask you to accept the updated Terms before continuing to use the authenticated service.</p>

      <h2>13. Contact</h2>
      <p>Questions about these Terms can be sent through <a href="/support">Plainstride Support</a>.</p>
    </article>`,
})));

router.get("/privacy", (c) => c.html(pageShell({
  title: "Plainstride Privacy Policy",
  description: "How Plainstride handles account, fitness, location, health, and feedback data.",
  path: "/privacy",
  content: `
    <article class="legal wrap">
      <p class="eyebrow">Privacy policy</p>
      <h1>Your run is personal.</h1>
      <p class="lede">This policy explains how Plainstride Labs Inc. handles information in the Plainstride iPhone and Android apps and related web services. Last updated December 19, 2026.</p>
      <div class="legal-card"><strong>Plainstride does not sell personal information or use it for third-party advertising.</strong></div>
      <h2>Information we handle</h2>
      <h3>Account information</h3><p>When you sign in with Apple or Google, we receive an account identifier and, when the provider makes it available, your name and email address. We also retain the version and time of your most recent Terms acceptance. We use this information to authenticate you, maintain your Plainstride account, and document the agreement governing the service.</p>
      <h3>Earlier Android waitlist signups</h3><p>If you previously joined the Android waitlist, we retain the email address you submitted for Android launch or early-access updates until those updates are complete or you ask us to remove it. We do not add waitlist addresses to unrelated marketing lists. New Android closed-testing enrollment is handled by Google Play.</p>
      <h3>Runner and fitness information</h3><p>Plainstride may use your profile, goals, experience, availability, readiness, workout feedback, training plans, recorded activities, and information you authorize us to import to provide your training guidance, coaching, activity analysis, and personalization. These uses include automatic updates and AI-assisted features for your own fitness experience, subject to the permissions you grant and applicable connected-service terms.</p>
      <h3>Location and activity routes</h3><p>Precise location is used while recording an outdoor activity. If you choose personal live activity sharing or join live group location sharing, precise location, route information, and available workout statistics are sent to our service and realtime delivery provider for that feature. Available statistics may include elapsed time, distance, pace, and heart rate. Approximate or one-shot location may be used to provide local weather context. Plainstride does not continuously collect location when these features are not active.</p>
      <h3>Apple Health and Health Connect</h3><p>With your permission, the iPhone app can read and write supported workout and fitness records through Apple Health. The Android app can read exercise sessions, distance, calories, and heart rate and can write completed workouts, distance, calories, heart rate, and workout routes through Health Connect. Imported health information may be used for training and personalization and synchronized with your Plainstride account. These permissions are optional, controlled through Apple Health or Health Connect, and health information is not used for advertising.</p>
      <h3>Garmin connection</h3><p>Our <a href="/privacy/garmin">Garmin privacy addendum</a> explains the optional Garmin Connect integration, including activity imports, planned workout and course exports, and your choices. Account linking and activity imports are in limited testing and are not generally available. Garmin-based AI-assisted personalization and exports are planned and are not enabled today.</p>
      <h3>Photos, voice, and music</h3><p>Activity photos are saved on your device and, when activity syncing is available, may be uploaded with the activity to restore it across your signed-in devices. Associated capture time and activity context may include pace, heart rate, distance, capture type, and precise coordinates. Voice input is used when you invoke speech features and may be processed by the operating system or a speech provider. Voice cheers you choose to send are uploaded and shared with the intended runner. Music integrations are used only for playback features you choose.</p>
      <p>Weight you save in your journal is private to your Plainstride account. Reading a scale photo online leaves the journal unchanged. Plainstride attaches a scale photo to your journal only when you choose to keep the photo and save the entry.</p>
      <h3>Usage, device, notification, and subscription information</h3><p>After you sign in, Firebase Analytics receives limited, allowlisted product-usage events from the iPhone and Android apps, linked to your Plainstride account identifier. Events use bounded properties such as platform, app section, feature, and result; they exclude precise coordinates, health facts, voice transcripts, prompts, and user-entered text. The analytics SDK may also provide app version, build, operating-system version, language, and standard device information. If you enable notifications, we process a push token, platform, app identifier, and locale. Apple, Google Play, and RevenueCat may process purchase or subscription information and entitlement status to manage access to paid features. We use this information to operate, understand, secure, and improve Plainstride, not for third-party advertising.</p>
      <h3>Feedback and diagnostics</h3><p>If you submit feedback from the iPhone app, we receive your report text, authenticated account ID and email, current app page, and any screenshot you leave attached. App version, device model, and iOS version are optional. Updated iPhone versions automatically include available, size-limited Plainstride logs when you intentionally submit a report. These logs can cover selected app and workout events from the past eight hours across launches, plus recent logs from the current session. Earlier versions let you choose whether to attach recent logs. Logs may be incomplete and use token, email, and precise-location filtering; the stored event history excludes user-entered text, raw routes, precise location, and health data. This report flow does not upload logs in the background. Your report or screenshot may contain visible health or location information, so review it before sending. Apple may separately provide TestFlight crash and usage diagnostics under your Apple settings. Google Play may provide testing, crash, and diagnostic information according to your Google account and Play settings.</p>
      <h3>Automatic Android crash diagnostics</h3>
      <p>The Android app uses Google’s Firebase Crashlytics and Firebase Sessions to automatically collect diagnostics, including before you sign in. Crash and app freeze reports can include stack traces, relevant app state, app and device details such as app version, Android version and device model, and Firebase-generated installation identifiers. Firebase Sessions records when a new app session starts, along with Firebase-generated session and installation identifiers, app and device details, and the network connection type, to help measure how often the app crashes. We use this information to diagnose and fix failures and measure app stability.</p>
      <p>Crash reports can include recent Firebase Analytics events collected after sign-in that help show what happened before a failure. Plainstride does not attach account IDs, custom fields, or custom app logs to Crashlytics reports. Google describes its handling and retention of crash data in its <a href="https://firebase.google.com/support/privacy">Firebase privacy information</a>.</p>
      <h2>How we use information</h2><ul><li>Provide authentication, activity recording, training guidance, progress, sharing, and support.</li><li>Use your profile, activities, and authorized imports to personalize your own training plans, coaching, recommendations, and analysis, including automatic and AI-assisted adjustments.</li><li>Maintain security, prevent abuse, diagnose failures, and improve the beta.</li><li>Meet legal obligations and enforce our agreements.</li></ul>
      <h2>Service providers</h2><p>Plainstride relies on Apple services; Google Play, Google Sign-In, Health Connect, Firebase, and Google Cloud; RevenueCat for subscription management; Ably for realtime delivery of live location and workout updates; email delivery services; and mapping, weather, music, AI, speech, or transcription providers to deliver app functionality, including automatic and AI-assisted personalization of your own training and analysis, subject to your permissions and applicable connected-service terms. They receive information reasonably needed to provide their services and process it under their applicable terms and safeguards. Sharing your personal information with a third-party AI provider requires clear disclosure and your explicit permission before that sharing begins.</p>
      <p>For online scale reading, Plainstride sends the selected photo to Google Gemini to read the displayed weight and unit only after you explicitly allow that photo to be sent. Google processes the photo under its applicable terms.</p>
      <h2>Sharing and visibility</h2><p>Your private plan, health context, and readiness reasons are not shown to other runners. Personal live activity sharing is optional: you select accepted Plainstride connections to invite, and recipients must sign in with the Plainstride account you invited to view the shared session. Live group location visibility follows authorized participation in the relevant group activity. The current in-app sharing flow does not use a public link that grants access to anyone who has it. Share live information only with people you trust.</p>
      <p>For in-app Social activity posts where <strong>Map visibility</strong> is available, you can hide the area around the route’s start and end or show the full route. This controls the route shown in that Social post; it does not change your original activity recording or images exported for sharing outside Plainstride. Review exported images before sharing them.</p>
      <h2>Retention and deletion</h2><p>Stopping personal live sharing or finishing the activity stops new live updates. Invited recipients who are signed in can retrieve the saved personal live-share snapshot from Plainstride for up to 24 hours after sharing ends or expires, whichever happens first. After that cutoff, Plainstride no longer serves the snapshot, even if scheduled cleanup has not yet run. Scheduled cleanup deletes the personal live-share record, including its stored location, route preview, location points, recipient records, and associated voice cheers; deletion timing depends on when cleanup runs.</p>
      <p>The original saved workout and its route are stored separately and remain in your activity history until you delete them or your account. The personal live-share cutoff and cleanup do not delete that workout.</p>
      <p>We retain account and server-backed app information while your account is active and as reasonably needed to operate and secure the service. Earlier Android waitlist addresses are kept until the related updates are complete or you ask us to remove yours. You can delete your account in <strong>Me → Settings → Delete Account</strong>; this deletes associated server account data and clears Plainstride app data on your device, subject to limited retention required for security, legal compliance, backups, or resolving disputes. Account deletion does not delete copies saved to your Apple Photos library, Google Photos, Apple Health, Health Connect, or other third-party services; manage those copies in the applicable service.</p>
      <h2>Your choices</h2><p>You can decline optional permissions, stop live sharing, choose the audience for social content, remove activities or photos in Plainstride, change Apple Health or Health Connect permissions, manage Android location, camera, microphone, and notification access in Android settings, sign out, or delete your account. Some features will not work without their related permission. To remove an earlier Android waitlist address, email <a href="mailto:info@plainstride.com">info@plainstride.com</a>.</p>
      <h2>Children</h2><p>Plainstride is not directed to children under 13, and we do not knowingly collect personal information from children under 13.</p>
      <h2>Changes</h2><p>We may update this policy as the beta evolves. We will update the date above and provide additional notice when a change is material.</p>
      <h2>Contact</h2><p>For privacy or support questions, visit <a href="/support">Plainstride Support</a> or email <a href="mailto:info@plainstride.com">info@plainstride.com</a>.</p>
    </article>`,
})));

router.get("/privacy/garmin", (c) => c.html(pageShell({
  title: "Garmin Privacy Addendum — Plainstride",
  description: "How Plainstride plans to handle data for its optional Garmin Connect integration.",
  path: "/privacy/garmin",
  content: `
    <article class="legal wrap">
      <p class="eyebrow">Garmin privacy addendum</p>
      <h1>Your Garmin data, your choice.</h1>
      <p class="lede">Last updated December 5, 2026. This addendum supplements the <a href="/privacy">Plainstride Privacy Policy</a> and describes the optional Garmin Connect integration planned by Plainstride Labs Inc.</p>
      <div class="legal-card"><strong>Garmin account linking and activity imports are in limited testing and are not generally available.</strong> Workout and course exports and Garmin-based AI-assisted personalization are planned and are not enabled today. Availability and data processing remain subject to your authorization and applicable Garmin API terms.</div>
      <h2>Optional connection and data</h2>
      <p>Connecting Garmin will be optional and require your explicit authorization. Subject to the permissions you grant and Garmin's approved API capabilities, we plan to import recorded activity dates, duration, distance, pace, heart rate, elevation, and GPS routes, together with the Garmin account identity and authorization tokens needed to associate and securely authorize the connection with your Plainstride account. Not every activity contains every metric. We do not promise historical activity backfill.</p>
      <p>When you choose to export, we plan to send workout instructions and their scheduled dates, and selected courses including the course name, coordinates, and course points, to Garmin Connect for use with compatible Garmin devices. Availability will depend on the approved APIs and device support.</p>
      <h2>Purpose and service providers</h2>
      <p>We use authorized Garmin data to display and synchronize your activities and training progress, support training calculations and activity analysis, and operate and secure the connection. Planned uses also include delivery of workouts and courses you choose to export. We host this integration on Google Cloud and use Google Cloud as a service provider to process and store the data needed for these functions. Garmin will receive the data you choose to export and handle it under Garmin's own privacy policy.</p>
      <h3>Planned AI-assisted personalization</h3>
      <p>We plan to use imported Garmin activities to personalize your own training plans, coaching, recommendations, and analysis, including automatic updates and AI-assisted features, only where permitted by the applicable Garmin API terms. Garmin-based AI-assisted personalization is not enabled today. Before any such AI processing begins, we will explain its nature and purpose, obtain your explicit consent, and provide an easy way to withdraw that consent. Authorizing the Garmin connection alone does not authorize AI processing. Any processing by AI service providers must also comply with the applicable Garmin API terms and the uses, choices, and service-provider terms in the <a href="/privacy">Plainstride Privacy Policy</a>.</p>
      <p>As described in the main Privacy Policy, we do not sell personal information or use it for third-party advertising.</p>
      <h2>Disconnecting and retention</h2>
      <p>You will be able to disconnect Garmin from Plainstride or revoke Plainstride's access through Garmin's account controls. Disconnecting will stop future synchronization, invalidate pending Garmin processing, and remove the stored connection credentials. It will not automatically delete activities previously imported into Plainstride: those activities will remain in your account until you delete them or request their deletion.</p>
      <p>You can delete your Plainstride account in <strong>Me → Settings → Delete Account</strong> or contact us for a deletion request. Account deletion will remove the Garmin connection and associated server account data, subject to the limited security, legal, backup, and dispute-related retention described in the main policy. Disconnecting or deleting Plainstride data does not delete copies already exported to Garmin or saved in another service; manage those copies in that service.</p>
      <h2>Your rights and contact</h2>
      <p>You may request access to, correction of, deletion of, or an export of your Garmin data and Garmin-derived data, and withdraw consent for future Garmin synchronization. Depending on where you live, you may also have rights to portability, restriction, or objection and the right to complain to a data protection authority. To exercise applicable rights or ask a privacy question, email <a href="mailto:info@plainstride.com">info@plainstride.com</a>. We may need to verify your identity to protect your account.</p>
      <p>We will update this notice and provide appropriate notice of material changes before enabling materially different Garmin data uses.</p>
      <p><a href="/privacy">Read the Plainstride Privacy Policy</a></p>
    </article>`,
})));

export default router;

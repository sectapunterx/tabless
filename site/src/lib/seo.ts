import type { Lang } from '../data/i18n';
import { GITHUB_URL, LICENSE_URL, url } from './site';

// Head links and XML must describe exactly the same group, including the default language.
export const languages = ['en', 'ru'] as const;

export function localizedUrls(path: string, origin: URL) {
  const en = new URL(url(path), origin).href;
  const ru = new URL(url('ru/' + path), origin).href;
  return { en, ru, 'x-default': en };
}

export function webSite(home: string) {
  return {
    '@context': 'https://schema.org',
    '@type': 'WebSite',
    '@id': home + '#website',
    name: 'Tabless',
    url: home,
    inLanguage: languages,
  };
}

export function softwareApplication(lang: Lang, description: string, home: string, image: string, screenshot: string) {
  return {
    '@context': 'https://schema.org',
    '@type': 'SoftwareApplication',
    '@id': new URL('/#app', home).href,
    name: 'Tabless',
    description,
    url: home,
    image,
    screenshot,
    applicationCategory: 'BusinessApplication',
    applicationSubCategory: lang === 'ru' ? 'Планировщик задач' : 'Task manager',
    operatingSystem: 'Windows x64, macOS 12+ on Apple silicon, Linux x86_64',
    offers: { '@type': 'Offer', price: '0', priceCurrency: 'USD', url: new URL('download/', home).href },
    license: LICENSE_URL,
    downloadUrl: new URL('download/', home).href,
    sameAs: [GITHUB_URL],
    inLanguage: languages,
    isAccessibleForFree: true,
  };
}

export function breadcrumbList(home: string, page: string, name: string) {
  return {
    '@context': 'https://schema.org',
    '@type': 'BreadcrumbList',
    itemListElement: [
      { '@type': 'ListItem', position: 1, name: 'Tabless', item: home },
      { '@type': 'ListItem', position: 2, name, item: page },
    ],
  };
}

export function faqPage(items: [string, string][]) {
  return {
    '@context': 'https://schema.org',
    '@type': 'FAQPage',
    mainEntity: items.map(([q, a]) => ({ '@type': 'Question', name: q, acceptedAnswer: { '@type': 'Answer', text: a.replaceAll('`', '') } })),
  };
}

/** For `<script type="application/ld+json" set:html=…>`: escape < so no text can close the tag. */
export function ld(data: unknown): string {
  return JSON.stringify(data).replace(/</g, '\\u003c');
}

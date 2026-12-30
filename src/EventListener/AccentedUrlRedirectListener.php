<?php

namespace App\EventListener;

use Symfony\Component\EventDispatcher\Attribute\AsEventListener;
use Symfony\Component\HttpFoundation\RedirectResponse;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\HttpKernel\Event\ExceptionEvent;
use Symfony\Component\HttpKernel\Exception\NotFoundHttpException;
use Symfony\Component\HttpKernel\KernelEvents;
use Symfony\Component\String\Slugger\SluggerInterface;

/**
 * Slugs never contain accents, but old links sometimes do
 * (".../pourquoi-investir-création-site-..."): on a 404 for such a page,
 * redirect permanently to the same path without accents.
 */
#[AsEventListener(event: KernelEvents::EXCEPTION)]
final class AccentedUrlRedirectListener
{
    public function __construct(private readonly SluggerInterface $slugger)
    {
    }

    public function __invoke(ExceptionEvent $event): void
    {
        $request = $event->getRequest();

        if (!$event->isMainRequest()
            || !$event->getThrowable() instanceof NotFoundHttpException
            || !$request->isMethodSafe()) {
            return;
        }

        $path = rawurldecode($request->getPathInfo());

        // Pages only, not missing files such as /images/blog/photo-é.jpg
        if (preg_match('/^[\x00-\x7F]*$/', $path) || preg_match('/\.[a-z0-9]{2,5}$/i', $path)) {
            return;
        }

        $segments = array_map(
            fn (string $segment): string => '' === $segment ? '' : $this->slugger->slug($segment)->lower()->toString(),
            explode('/', $path),
        );

        $target = $request->getBaseUrl().implode('/', $segments);
        if (null !== $query = $request->getQueryString()) {
            $target .= '?'.$query;
        }

        $event->setResponse(new RedirectResponse($target, Response::HTTP_MOVED_PERMANENTLY));
    }
}

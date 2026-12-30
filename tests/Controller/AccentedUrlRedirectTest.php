<?php

namespace App\Tests\Controller;

use Symfony\Bundle\FrameworkBundle\Test\WebTestCase;
use Symfony\Component\HttpFoundation\Response;

class AccentedUrlRedirectTest extends WebTestCase
{
    public function testAccentedPathRedirectsToPathWithoutAccents(): void
    {
        $client = static::createClient();
        $client->request('GET', '/web-conseils/'.rawurlencode('pourquoi-investir-création-site-internet'));

        $this->assertResponseStatusCodeSame(Response::HTTP_MOVED_PERMANENTLY);
        $this->assertResponseRedirects('/web-conseils/pourquoi-investir-creation-site-internet');
    }

    public function testQueryStringIsKept(): void
    {
        $client = static::createClient();
        $client->request('GET', '/'.rawurlencode('réalisations-à-découvrir').'?page=2');

        $this->assertResponseRedirects('/realisations-a-decouvrir?page=2', Response::HTTP_MOVED_PERMANENTLY);
    }

    public function testPathWithoutAccentsStaysNotFound(): void
    {
        $client = static::createClient();
        $client->request('GET', '/web-conseils/page-qui-n-existe-pas');

        $this->assertResponseStatusCodeSame(Response::HTTP_NOT_FOUND);
    }

    public function testMissingFileIsNotRedirected(): void
    {
        $client = static::createClient();
        $client->request('GET', '/images/blog/'.rawurlencode('photo-été.jpg'));

        $this->assertResponseStatusCodeSame(Response::HTTP_NOT_FOUND);
    }
}
